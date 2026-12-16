//! 过渡基线回归测试：上传重试耗尽后仍能接收下一版云端配置。

use super::base::{load_base, sync_target};
use super::flow::{run_webdav_sync, SyncError, MAX_SYNC_ATTEMPTS};
use super::test_support::{phone_archive, temp_store, SERIAL};
use super::v2_blob::deflate_raw;
use super::v2_fake_dav::Shared;
use super::v2_flow_tests::{config, server, store_of};
use super::v2_manifest::Manifest;
use super::v2_segment::split;
use serde_json::json;

const MANIFEST_KEY: &str = "iDuanJu/sync2/manifest.json";

fn seed_remote(dav: &Shared, enable_cms: bool, home_order: &[&str]) {
    let archive = phone_archive(json!({
        "adultUnlocked": false,
        "homePrefs": { "enableCMS": enable_cms, "homeOrder": home_order }
    }));
    let segments = split(&archive).unwrap();
    let manifest = Manifest::from_segments(&segments).unwrap();
    let mut dav = dav.lock();
    for (name, raw) in &segments {
        let sha = &manifest.segments[name].sha256;
        dav.seed(&format!("iDuanJu/sync2/blobs/{sha}"), deflate_raw(raw).unwrap());
    }
    dav.seed(MANIFEST_KEY, manifest.encode().unwrap());
}

#[tokio::test(flavor = "multi_thread")]
async fn conflict_failure_saves_interim_base_so_next_sync_adopts_newer_remote() {
    let _serial = SERIAL.lock().await;
    let t = temp_store("flow_interim");
    let (dav, url) = server().await;
    let cfg = config(&url);
    let store = store_of(&t);
    seed_remote(&dav, true, &["a", "b"]);
    run_webdav_sync(&store, &cfg).await.unwrap();
    let target = sync_target(&cfg);
    let initial_base = load_base(&t.store.data_dir, &target).unwrap();

    // 本机只改成人内容开关，云端关闭采集站并改首页排序，且本轮上传全部遇到 412。
    store.write().state.settings.show_adult = true;
    seed_remote(&dav, false, &["b", "a"]);
    {
        let mut dav = dav.lock();
        dav.foreign_path = Some(MANIFEST_KEY.into());
        dav.foreign_writes = MAX_SYNC_ATTEMPTS;
    }
    let error = run_webdav_sync(&store, &cfg).await.unwrap_err();
    assert!(matches!(error, SyncError::Conflict(n) if n == MAX_SYNC_ATTEMPTS));
    assert!(!store.read().state.settings.enable_maccms);
    assert_eq!(store.read().state.settings.home_source_order, vec!["b", "a"]);
    let interim_base = load_base(&t.store.data_dir, &target).unwrap();
    assert_ne!(interim_base.groups, initial_base.groups);

    // 下一版云端重新启用采集站并改回排序，过渡基线应避免旧云端值被识别为本机改动。
    seed_remote(&dav, true, &["a", "b"]);
    run_webdav_sync(&store, &cfg).await.unwrap();
    let guard = store.read();
    assert!(guard.state.settings.show_adult, "保留本机改动");
    assert!(guard.state.settings.enable_maccms, "采用云端最新值");
    assert_eq!(
        guard.state.settings.home_source_order,
        vec!["a", "b"],
        "采用云端最新值"
    );
}
