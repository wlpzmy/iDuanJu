//! 同步 v2 集成测试：对进程内假 WebDAV 服务做真实增量读写。

use super::base::{load_base, sync_target};
use super::flow::{run_webdav_pull, run_webdav_push, run_webdav_sync};
use super::test_support::{cms, phone_archive, sub, temp_store, TempStore, SERIAL};
use super::v2_blob::inflate_verified;
use super::v2_fake_dav::{self, Shared};
use super::v2_manifest::Manifest;
use crate::library::{encode_idjbackup, LibraryStore};
use crate::models::WebDavConfig;
use parking_lot::RwLock;
use serde_json::{json, Value};
use std::collections::BTreeSet;
use std::sync::Arc;

const ROOT: &str = "iDuanJu";
const V1_KEY: &str = "iDuanJu/sync.idjbackup";
const MANIFEST_KEY: &str = "iDuanJu/sync2/manifest.json";
const PREVIOUS_KEY: &str = "iDuanJu/sync2/manifest.previous.json";
const BLOB_PREFIX: &str = "iDuanJu/sync2/blobs/";

pub fn config(url: &str) -> WebDavConfig {
    WebDavConfig {
        url: url.to_string(),
        username: "u".into(),
        password: "p".into(),
        remote_path: "iDuanJu/sync.idjbackup".into(),
        auto_sync: false,
        last_sync_ms: None,
    }
}

pub fn store_of(t: &TempStore) -> RwLock<LibraryStore> {
    RwLock::new(LibraryStore::open(t.store.data_dir.clone()).expect("打开测试目录"))
}

pub async fn server() -> (Shared, String) {
    let dav: Shared = Arc::default();
    let url = v2_fake_dav::start(dav.clone()).await;
    (dav, url)
}

pub fn manifest_of(dav: &Shared) -> Manifest {
    let bytes = dav
        .lock()
        .body_of(MANIFEST_KEY)
        .cloned()
        .expect("云端应有 manifest");
    Manifest::decode(&bytes).expect("manifest 可解析")
}

fn segment_json(dav: &Shared, name: &str) -> Value {
    let manifest = manifest_of(dav);
    let segment = &manifest.segments[name];
    let key = format!("{BLOB_PREFIX}{}", segment.sha256);
    let blob = dav.lock().body_of(&key).cloned().expect("云端应有段 blob");
    let raw = inflate_verified(&blob, &segment.sha256, segment.bytes).expect("段校验通过");
    serde_json::from_slice(&raw).expect("段是 JSON")
}

#[tokio::test(flavor = "multi_thread")]
async fn first_sync_uploads_six_segments_without_touching_v1() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_first");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    store.write().state.maccms_sites = vec![cms("a", "A")];
    let a_sub = sub("a", "A");
    let a_sub_url = a_sub.url.clone();
    store.write().state.subscriptions = vec![a_sub];

    run_webdav_sync(&store, &cfg).await.expect("首次同步");

    {
        let dav_guard = dav.lock();
        assert!(
            dav_guard.mkcols.contains(&format!("{ROOT}/sync2")),
            "需要建 v2 目录"
        );
        assert!(dav_guard.mkcols.contains(&format!("{ROOT}/sync2/blobs")));
        assert!(dav_guard.body_of(V1_KEY).is_none(), "v2 不写 v1 文件");
        let manifest_index = dav_guard
            .puts
            .iter()
            .position(|key| key == MANIFEST_KEY)
            .expect("manifest 最后提交");
        assert_eq!(
            dav_guard.header_of(manifest_index, "if-none-match").as_deref(),
            Some("*")
        );
        assert!(dav_guard.header_of(manifest_index, "if-match").is_none());
    }
    let manifest = manifest_of(&dav);
    assert_eq!(manifest.segments.len(), 6);
    let unique: BTreeSet<String> = manifest.shas().into_iter().collect();
    assert_eq!(
        dav.lock().blob_keys(BLOB_PREFIX).len(),
        unique.len(),
        "每段一个内容寻址 blob（空段共享同一 blob）"
    );
    assert_eq!(segment_json(&dav, "portable")["cmsSites"][0]["key"], json!("a"));
    assert_eq!(
        segment_json(&dav, "portable")["pluginSubscriptions"][0]["url"],
        json!(a_sub_url)
    );
    let base = load_base(&t.store.data_dir, &sync_target(&cfg)).expect("上传成功后写基线");
    assert!(base.collections["cmsSites"].contains_key("a"));
    assert!(base.collections["pluginSubscriptions"].contains_key(&a_sub_url));
    assert!(
        load_base(&t.store.data_dir, "other|target|u").is_none(),
        "target 不一致视为没有基线"
    );
    assert_eq!(manifest_of(&dav).segments.len(), 6);
}

#[tokio::test(flavor = "multi_thread")]
async fn unchanged_round_issues_no_put_at_all() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_noop");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    store.write().state.maccms_sites = vec![cms("a", "A")];
    run_webdav_sync(&store, &cfg).await.expect("首次同步");
    let puts_before = dav.lock().puts.len();
    let version_before = manifest_of(&dav);

    run_webdav_sync(&store, &cfg).await.expect("第二轮同步");

    let dav_guard = dav.lock();
    assert_eq!(dav_guard.puts.len(), puts_before, "无变化不得有任何 PUT");
    assert!(dav_guard.deletes.is_empty(), "无变化不得回收 blob");
    drop(dav_guard);
    assert_eq!(manifest_of(&dav), version_before, "无变化不得替换 manifest");
    assert!(
        dav.lock().body_of(PREVIOUS_KEY).is_none(),
        "无变化不得写入 previous"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn only_changed_segment_is_uploaded() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_delta");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    store.write().state.maccms_sites = vec![cms("a", "A")];
    run_webdav_sync(&store, &cfg).await.expect("首次同步");
    let before = manifest_of(&dav);
    dav.lock().puts.clear();

    store.write().state.maccms_sites = vec![cms("a", "A"), cms("b", "B")];
    run_webdav_sync(&store, &cfg).await.expect("增量同步");

    let dav_guard = dav.lock();
    assert_eq!(dav_guard.puts_under(BLOB_PREFIX).len(), 1, "只上传变化的段");
    let previous = dav_guard
        .body_of(PREVIOUS_KEY)
        .cloned()
        .expect("写入上一代 manifest");
    drop(dav_guard);
    assert_eq!(Manifest::decode(&previous).expect("上一代可解析"), before);
    let after = manifest_of(&dav);
    let changed: Vec<String> = after
        .segments
        .iter()
        .filter(|(name, segment)| before.segments.get(*name) != Some(segment))
        .map(|(name, _)| name.clone())
        .collect();
    assert_eq!(changed, vec!["portable".to_string()], "采集站只影响 portable 段");
}

#[tokio::test(flavor = "multi_thread")]
async fn only_missing_segment_is_downloaded() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_pull");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    store.write().state.maccms_sites = vec![cms("a", "A")];
    run_webdav_sync(&store, &cfg).await.expect("首次同步");
    let manifest = manifest_of(&dav);
    let sha = manifest.sha_of("legado").expect("legado 段").to_string();
    let cached = t.store.data_dir.join("sync2").join("blobs").join(&sha);
    std::fs::remove_file(&cached).expect("删除一段缓存");
    dav.lock().gets.clear();
    dav.lock().puts.clear();

    run_webdav_sync(&store, &cfg).await.expect("第二轮同步");

    let dav_guard = dav.lock();
    let blob_gets: Vec<String> = dav_guard
        .gets
        .iter()
        .filter(|key| key.starts_with(BLOB_PREFIX))
        .cloned()
        .collect();
    assert_eq!(
        blob_gets,
        vec![format!("{BLOB_PREFIX}{sha}")],
        "只下载缓存缺失的段"
    );
    assert!(dav_guard.puts.is_empty(), "本地无改动不 PUT");
    drop(dav_guard);
    assert!(cached.is_file(), "下载后回填缓存");
}

#[tokio::test(flavor = "multi_thread")]
async fn reads_v1_archive_then_writes_v2() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_v1read");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let archive = phone_archive(json!({
        "cmsSites": [{ "key": "c1", "name": "C1", "api": "https://c1.example.com/api.php/provide/vod" }]
    }));
    let v1_bytes = encode_idjbackup(&archive).expect("生成 v1 归档");
    dav.lock().seed(V1_KEY, v1_bytes.clone());
    let store = store_of(&t);

    run_webdav_sync(&store, &cfg).await.expect("回退读取 v1");

    assert_eq!(dav.lock().body_of(V1_KEY), Some(&v1_bytes), "v1 文件不得修改");
    assert_eq!(manifest_of(&dav).segments.len(), 6, "合并结果写到 sync2");
    assert!(
        store
            .read()
            .state
            .maccms_sites
            .iter()
            .any(|site| site.key == "c1"),
        "v1 内容要合入本机"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn peer_metadata_is_preserved_and_second_round_skips_put() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_meta");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let archive = phone_archive(json!({ "cmsSites": [] }));
    dav.lock()
        .seed(V1_KEY, encode_idjbackup(&archive).expect("生成 v1 归档"));
    let store = store_of(&t);

    run_webdav_sync(&store, &cfg).await.expect("首轮读取 v1");
    let prefs = segment_json(&dav, "prefs");
    assert_eq!(prefs["appVersion"], json!("1.0.11"), "必须保留对端 appVersion");
    assert_eq!(
        prefs["createdAt"],
        json!(786_240_000_i64),
        "必须保留对端 createdAt"
    );

    let puts_before = dav.lock().puts.len();
    run_webdav_sync(&store, &cfg).await.expect("第二轮同步");
    assert_eq!(
        dav.lock().puts.len(),
        puts_before,
        "保留对端元数据后第二轮必须零 PUT"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn corrupt_manifest_fails_without_v1_fallback() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_broken");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let archive =
        phone_archive(json!({ "cmsSites": [{ "key": "c9", "name": "C9", "api": "https://c9/api" }] }));
    dav.lock()
        .seed(V1_KEY, encode_idjbackup(&archive).expect("生成 v1 归档"));
    dav.lock().seed(MANIFEST_KEY, b"{broken".to_vec());
    let store = store_of(&t);

    let error = run_webdav_sync(&store, &cfg)
        .await
        .expect_err("manifest 损坏必须报错");

    assert!(
        matches!(error, super::flow::SyncError::Parse(_)),
        "损坏 manifest 不得回退 v1：{error}"
    );
    assert!(dav.lock().puts.is_empty(), "报错时不写任何东西");
    assert!(store.read().state.maccms_sites.is_empty(), "不得恢复半份归档");
}

#[tokio::test(flavor = "multi_thread")]
async fn v2_sync_with_phone_progress_favorites_cms_music_is_idempotent_and_no_doubling() {
    use crate::maccms_tvbox::cms_site_key;
    use base64::{engine::general_purpose::URL_SAFE_NO_PAD as B64_URL, Engine as _};

    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_nodup");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let api = "https://ffzy.example.com/api.php/provide/vod";
    let key = cms_site_key(api);
    let plugin_sid = format!("plugin:com.example.site:{}", B64_URL.encode("vid_42"));
    let archive = phone_archive(json!({
        "cmsSites": [{ "key": key, "name": "非凡", "api": api, "adult": false, "enabled": true, "origin": "订阅" }],
        "progress": [
            { "sid": "7451234567890", "title": "红果剧", "cover": "", "epIndex": 2, "ep": 3, "sec": 45.0, "dur": 120.0, "updatedAtMs": 1_750_000_000_000i64 },
            { "sid": plugin_sid, "title": "插件剧", "cover": "", "epIndex": 0, "ep": 1, "sec": 10.0, "dur": 90.0, "updatedAtMs": 1_750_000_000_001i64 },
            { "sid": format!("cms:{key}:888"), "title": "采集剧", "cover": "", "epIndex": 0, "ep": 1, "sec": 5.0, "dur": 60.0, "updatedAtMs": 1_750_000_000_002i64 }
        ],
        "favorites": [
            { "sid": "7451234567890", "title": "红果剧", "cover": "", "updatedAtMs": 1_750_000_000_000i64 },
            { "sid": plugin_sid, "title": "插件剧", "cover": "", "updatedAtMs": 1_750_000_000_001i64 }
        ],
        "music": {
            "favorites": [
                { "id": "mf:src1:qq:101", "source": "plugin", "sourceTrackId": "qq:101", "pluginId": "mf:src1",
                  "title": "曲目", "artist": "歌手", "album": "", "coverURL": "", "durationSec": 200.0 }
            ]
        }
    }));
    dav.lock()
        .seed(V1_KEY, encode_idjbackup(&archive).expect("生成 v1 归档"));
    let store = store_of(&t);

    run_webdav_sync(&store, &cfg).await.expect("首轮同步");
    let portable = segment_json(&dav, "portable");
    assert_eq!(portable["cmsSites"].as_array().unwrap().len(), 1);
    assert_eq!(portable["progress"].as_array().unwrap().len(), 3);
    assert_eq!(portable["favorites"].as_array().unwrap().len(), 2);
    assert_eq!(portable["music"]["favorites"].as_array().unwrap().len(), 1);

    // 第二轮无本地改动：必须零 PUT，且所有集合数量保持不变
    let puts_before = dav.lock().puts.len();
    run_webdav_sync(&store, &cfg).await.expect("第二轮同步");
    assert_eq!(dav.lock().puts.len(), puts_before, "第二轮无改动不得有任何 PUT");
    let s = store.read();
    assert_eq!(s.state.maccms_sites.len(), 1);
    assert_eq!(s.state.history.len(), 3);
    assert_eq!(s.state.favorites.len(), 2);
    assert_eq!(s.state.music_favorites.len(), 1);
}

#[tokio::test]
async fn push_only_emits_tombstones_and_pull_only_is_cloud_first_with_baseline() {
    let _g = SERIAL.lock().await;
    let t1 = temp_store("v2_push_dev1");
    let t2 = temp_store("v2_pull_dev2");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let s1 = store_of(&t1);
    let s2 = store_of(&t2);

    // Device 1 adds two subscriptions and pushes
    {
        let mut g = s1.write();
        g.state.subscriptions.push(sub("alpha", "Alpha"));
        g.state.subscriptions.push(sub("beta", "Beta"));
        g.save().unwrap();
    }
    run_webdav_push(&s1, &cfg).await.expect("dev1 首次仅上传");
    assert!(load_base(&t1.store.data_dir, &sync_target(&cfg)).is_some());

    // Device 2 has a different local subscription, then pulls (cloud-first)
    {
        let mut g = s2.write();
        g.state.subscriptions.push(sub("gamma", "Gamma"));
        g.save().unwrap();
    }
    let _ = run_webdav_pull(&s2, &cfg).await.expect("dev2 仅拉取");
    {
        let g = s2.read();
        let names: Vec<&str> = g.state.subscriptions.iter().map(|s| s.name.as_str()).collect();
        assert!(names.contains(&"Alpha") && names.contains(&"Beta"));
    }
    assert!(
        load_base(&t2.store.data_dir, &sync_target(&cfg)).is_some(),
        "pullOnly 完成后必须写入云端基线"
    );

    // Device 1 removes Beta locally and pushes -> tombstone must propagate to cloud!
    {
        let mut g = s1.write();
        g.state.subscriptions.retain(|s| s.name != "Beta");
        g.save().unwrap();
    }
    run_webdav_push(&s1, &cfg).await.expect("dev1 删除后仅上传");
    let portable = segment_json(&dav, "portable");
    let tombstones = portable["configTombstones"]["pluginSubscriptions"]
        .as_object()
        .expect("pushOnly 必须写入 pluginSubscriptions 删除记录");
    assert!(
        tombstones.contains_key("https://beta.example.com/subscription.json"),
        "应包含 Beta 的删除记录: {tombstones:?}"
    );

    // Device 2 pulls again -> Beta is removed!
    let _ = run_webdav_pull(&s2, &cfg).await.expect("dev2 再次仅拉取");
    let g2 = s2.read();
    assert!(
        !g2.state.subscriptions.iter().any(|s| s.name == "Beta"),
        "删除记录应在拉取时移除 Beta"
    );
}
