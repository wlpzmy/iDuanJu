//! 同步 v2 的两代保留、缓存降级与 412 冲突测试。

use super::base::{load_base, sync_target};
use super::flow::{run_webdav_sync, SyncError, MAX_SYNC_ATTEMPTS};
use super::test_support::{cms, temp_store, SERIAL};
use super::v2_flow_tests::{config, manifest_of, server, store_of};
use super::v2_manifest::Manifest;
use std::collections::BTreeSet;

const MANIFEST_KEY: &str = "iDuanJu/sync2/manifest.json";
const PREVIOUS_KEY: &str = "iDuanJu/sync2/manifest.previous.json";
const BLOB_PREFIX: &str = "iDuanJu/sync2/blobs/";

fn shas(manifest: &Manifest) -> BTreeSet<String> {
    manifest.shas().into_iter().collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn two_generation_cleanup_keeps_referenced_blobs() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_cleanup");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    store.write().state.maccms_sites = vec![cms("a", "A")];
    run_webdav_sync(&store, &cfg).await.expect("第一轮");
    let first = manifest_of(&dav);
    store.write().state.maccms_sites = vec![cms("b", "B")];
    run_webdav_sync(&store, &cfg).await.expect("第二轮");
    let second = manifest_of(&dav);
    store.write().state.maccms_sites = vec![cms("c", "C")];
    run_webdav_sync(&store, &cfg).await.expect("第三轮");
    let third = manifest_of(&dav);

    let dav_guard = dav.lock();
    let keep: BTreeSet<String> = shas(&second).union(&shas(&third)).cloned().collect();
    for sha in shas(&first) {
        let key = format!("{BLOB_PREFIX}{sha}");
        if keep.contains(&sha) {
            assert!(
                dav_guard.body_of(&key).is_some(),
                "两代仍引用的 blob 必须保留：{sha}"
            );
        } else {
            assert!(
                dav_guard.body_of(&key).is_none(),
                "只剩前一代引用的 blob 必须回收：{sha}"
            );
        }
    }
    assert!(!dav_guard.deletes.is_empty(), "第三轮之后应有回收动作");
    let previous = dav_guard
        .body_of(PREVIOUS_KEY)
        .cloned()
        .expect("previous 记录第二代");
    drop(dav_guard);
    assert_eq!(Manifest::decode(&previous).expect("previous 可解析"), second);
}

#[tokio::test(flavor = "multi_thread")]
async fn unchanged_round_does_not_advance_generations_or_delete() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_skip_delete");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    store.write().state.maccms_sites = vec![cms("a", "A")];
    run_webdav_sync(&store, &cfg).await.expect("第一轮");
    let first = manifest_of(&dav);
    store.write().state.maccms_sites = vec![cms("b", "B")];
    run_webdav_sync(&store, &cfg).await.expect("第二轮");
    let second = manifest_of(&dav);
    // 第二轮提交后 previous 仍是「空」，第一代独占的 blob 还在云端
    let exclusive: Vec<String> = shas(&first).difference(&shas(&second)).cloned().collect();
    assert!(!exclusive.is_empty(), "用例前提：第一代有独占 blob");
    let previous_before = dav.lock().body_of(PREVIOUS_KEY).cloned();
    let puts_before = dav.lock().puts.len();

    run_webdav_sync(&store, &cfg).await.expect("无变化轮");

    {
        let dav_guard = dav.lock();
        assert_eq!(dav_guard.puts.len(), puts_before, "无变化轮不写任何东西");
        assert!(dav_guard.deletes.is_empty(), "无变化轮不得触发两代回收");
        assert_eq!(
            dav_guard.body_of(PREVIOUS_KEY).cloned(),
            previous_before,
            "previous 不得推进"
        );
        for sha in &exclusive {
            assert!(
                dav_guard.body_of(&format!("{BLOB_PREFIX}{sha}")).is_some(),
                "无变化轮不得删 previous 独占 blob"
            );
        }
    }
    assert_eq!(manifest_of(&dav), second, "manifest 不变");

    assert_next_change_reclaims(&store, &cfg, &dav, &second, &exclusive).await;
}

/// 再改一次才会推进代际并回收第一代独占 blob。
async fn assert_next_change_reclaims(
    store: &parking_lot::RwLock<crate::library::LibraryStore>,
    cfg: &crate::models::WebDavConfig,
    dav: &super::v2_fake_dav::Shared,
    second: &Manifest,
    exclusive: &[String],
) {
    store.write().state.maccms_sites = vec![cms("c", "C")];
    run_webdav_sync(store, cfg).await.expect("变化轮");
    let third = manifest_of(dav);
    let dav_guard = dav.lock();
    for sha in exclusive {
        let still_used = shas(second).contains(sha) || shas(&third).contains(sha);
        if !still_used {
            assert!(
                dav_guard.body_of(&format!("{BLOB_PREFIX}{sha}")).is_none(),
                "提交新代后回收"
            );
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn corrupt_cache_entry_is_refetched() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_bad_cache");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    store.write().state.maccms_sites = vec![cms("a", "A")];
    run_webdav_sync(&store, &cfg).await.expect("第一轮");
    let sha = manifest_of(&dav)
        .sha_of("portable")
        .expect("portable 段")
        .to_string();
    let cached = t.store.data_dir.join("sync2").join("blobs").join(&sha);
    std::fs::write(&cached, b"broken").expect("破坏缓存");
    dav.lock().gets.clear();
    dav.lock().puts.clear();

    run_webdav_sync(&store, &cfg).await.expect("损坏缓存按未命中处理");

    let dav_guard = dav.lock();
    assert_eq!(
        dav_guard
            .gets
            .iter()
            .filter(|key| key.starts_with(BLOB_PREFIX))
            .count(),
        1,
        "损坏缓存要重新下载"
    );
    assert!(dav_guard.puts.is_empty(), "缓存损坏不影响「无变化不 PUT」");
    drop(dav_guard);
    assert!(
        std::fs::read(&cached).is_ok_and(|bytes| bytes != b"broken"),
        "缓存被覆盖修复"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn manifest_conflict_retries_whole_round() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_retry");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    store.write().state.maccms_sites = vec![cms("a", "A")];
    run_webdav_sync(&store, &cfg).await.expect("第一轮");
    dav.lock().puts.clear();
    dav.lock().put_headers.clear();
    dav.lock().foreign_writes = 1;
    dav.lock().foreign_path = Some(MANIFEST_KEY.to_string());
    store.write().state.maccms_sites = vec![cms("b", "B")];

    run_webdav_sync(&store, &cfg).await.expect("412 之后整轮重来");

    let dav_guard = dav.lock();
    let tags: Vec<_> = dav_guard
        .put_headers
        .iter()
        .filter(|(key, _)| key == MANIFEST_KEY)
        .map(|(_, headers)| headers["if-match"].to_str().unwrap())
        .collect();
    assert_eq!(tags, ["\"1\"", "\"2\""], "412 之后用重新读取的 ETag 重试");
    drop(dav_guard);
    assert!(load_base(&t.store.data_dir, &sync_target(&cfg)).is_some());
}

#[tokio::test(flavor = "multi_thread")]
async fn gives_up_after_max_attempts() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("v2_giveup");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    store.write().state.maccms_sites = vec![cms("a", "A")];
    run_webdav_sync(&store, &cfg).await.expect("第一轮");
    let before = manifest_of(&dav);
    dav.lock().puts.clear();
    dav.lock().foreign_writes = usize::MAX;
    dav.lock().foreign_path = Some(MANIFEST_KEY.to_string());
    store.write().state.maccms_sites = vec![cms("z", "Z")];

    let error = run_webdav_sync(&store, &cfg).await.expect_err("一直冲突必须放弃");

    assert!(
        matches!(error, SyncError::Conflict(n) if n == MAX_SYNC_ATTEMPTS),
        "{error}"
    );
    assert_eq!(
        dav.lock()
            .puts
            .iter()
            .filter(|key| key.as_str() == MANIFEST_KEY)
            .count(),
        MAX_SYNC_ATTEMPTS
    );
    assert_eq!(manifest_of(&dav), before, "没提交成功就不换 manifest");
}
