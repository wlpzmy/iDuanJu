import SwiftUI
import UniformTypeIdentifiers
import CoreImage.CIFilterBuiltins

/// 二级页：单个订阅源内的插件目录（支持搜索、类型筛选、安装状态筛选、按当前筛选批量安装）。
struct PluginSubscriptionDetailView: View {
    private enum InstallState: String, CaseIterable {
        case all = "全部", missing = "未安装", updatable = "可更新", installed = "已安装"
    }

    let subURL: String
    @ObservedObject private var store = PluginStore.shared
    @ObservedObject private var cms = CMSStore.shared
    @ObservedObject private var gate = SourceGate.shared
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var selectedType: String = "all"
    @State private var stateFilter: InstallState = .all
    @State private var pending: PendingInstall?
    @State private var batch: BatchInstall?
    @State private var busy: String?
    @State private var busyLabel = "正在下载插件…"
    @State private var message: String?
    @State private var confirmDelete = false

    private var subscription: PluginSubscription? {
        store.subscriptions.first { $0.url == subURL }
    }

    private var visibleEntries: [PluginSubscription.Entry] {
        guard let s = subscription else { return [] }
        return s.plugins.filter { !($0.adult ?? true) || gate.unlocked }
    }

    private var presentTypes: [PluginType] {
        let raw = Set(visibleEntries.compactMap { $0.type.flatMap(PluginType.init(rawValue:)) })
        return PluginType.workbenchOrder.filter { raw.contains($0) }
    }

    private var filteredEntries: [PluginSubscription.Entry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return visibleEntries.filter { e in
            if selectedType != "all", e.type != selectedType { return false }
            let inst = store.plugin(e.id)
            let hasUpd = inst != nil && e.version != nil && PluginManifest.compare(e.version!, inst!.manifest.version) > 0
            switch stateFilter {
            case .all: break
            case .missing: if inst != nil { return false }
            case .updatable: if !hasUpd { return false }
            case .installed: if inst == nil { return false }
            }
            guard !q.isEmpty else { return true }
            return e.name.localizedCaseInsensitiveContains(q)
                || e.id.localizedCaseInsensitiveContains(q)
                || (e.description ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    private var actionableInView: [PluginSubscription.Entry] {
        filteredEntries.filter { e in
            guard let inst = store.plugin(e.id) else { return true }
            return e.version != nil && PluginManifest.compare(e.version!, inst.manifest.version) > 0
        }
    }

    var body: some View {
        let sub = subscription
        let rows = filteredEntries
        let actionable = actionableInView

        List {
            if let sub {
                // Header card + search + filters
                Group {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Circle().fill(sub.error != nil ? DSTone.danger : STVTheme.ok).frame(width: 8, height: 8)
                            Text(sub.error ?? "共 \(visibleEntries.count) 个插件 · 已安装 \(visibleEntries.filter { store.plugin($0.id) != nil }.count) 个")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(sub.error != nil ? STVTheme.accentWarm : STVTheme.secondary)
                            Spacer(minLength: 0)
                        }
                        Text(sub.url)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(STVTheme.tertiary)
                            .textSelection(.enabled)
                        if actionable.count > 1 {
                            Button {
                                installBatch(actionable, subURL: sub.url)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 13, weight: .semibold))
                                    Text("安装 / 更新当前筛选（\(actionable.count)）").font(.system(size: 13.5, weight: .semibold))
                                }
                                .foregroundStyle(STVTheme.onAccent)
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .background(Capsule().fill(STVTheme.accent))
                            }
                            .buttonStyle(PressScale())
                            .padding(.top, 4)
                            .accessibilityIdentifier("plugins.sub.installAll")
                        }
                    }
                    .padding(14)
                    .background(STVTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(STVTheme.cardBorder, lineWidth: 1))
                    .padding(.horizontal, 16).padding(.top, 6)

                    DSTextField("在当前订阅中搜索插件…", text: $query, icon: "magnifyingglass")
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(.horizontal, 16).padding(.top, 10)

                    if presentTypes.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Button {
                                    DS.tick(); withAnimation(DS.select) { selectedType = "all" }
                                } label: { Text("全部分类 \(visibleEntries.count)") }
                                    .buttonStyle(ToneChipStyle(on: selectedType == "all", small: true))
                                ForEach(presentTypes, id: \.self) { t in
                                    let c = visibleEntries.filter { $0.type == t.rawValue }.count
                                    Button {
                                        DS.tick(); withAnimation(DS.select) { selectedType = t.rawValue }
                                    } label: { Text("\(t.label) \(c)") }
                                        .buttonStyle(ToneChipStyle(on: selectedType == t.rawValue, small: true))
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .compatScrollBounceBasedOnSize(axes: .horizontal)
                        .mask(FadeMask())
                        .padding(.top, 10)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(InstallState.allCases, id: \.self) { st in
                                Button {
                                    DS.tick(); withAnimation(DS.select) { stateFilter = st }
                                } label: { Text(st.rawValue) }
                                    .buttonStyle(ToneChipStyle(on: stateFilter == st, small: true))
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .compatScrollBounceBasedOnSize(axes: .horizontal)
                    .padding(.top, 8).padding(.bottom, 8)
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)

                if rows.isEmpty {
                    DSEmptyState("没有匹配的条目", systemImage: "magnifyingglass", actionTitle: "重置筛选") {
                        query = ""; selectedType = "all"; stateFilter = .all
                    }
                    .padding(.top, 24)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { idx, e in
                        entryRow(e, subURL: sub.url)
                            .overlay(alignment: .top) { if idx > 0 { Hairline().padding(.leading, 56) } }
                            .padding(.horizontal, 14)
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                            .listRowSeparator(.hidden)
                            .listRowBackground(CardSlice(first: idx == 0, last: idx == rows.count - 1).padding(.horizontal, 16))
                    }
                }

                // CMS entries bundled in this subscription
                let cmsEntries = gate.enableCMS ? sub.cms.filter { !($0.adult ?? false) || gate.unlocked } : []
                if !cmsEntries.isEmpty {
                    Text("包含采集站（\(cmsEntries.count)）")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(STVTheme.secondary)
                        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 4)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
                    ForEach(Array(cmsEntries.enumerated()), id: \.element.id) { idx, c in
                        HStack(spacing: 10) {
                            IconWell(systemName: "server.rack", size: 30, corner: 8, tint: STVTheme.secondary, ground: STVTheme.glass)
                            Text(c.name).font(.system(size: 14.5, weight: .medium)).foregroundStyle(STVTheme.text).lineLimit(1)
                            Spacer(minLength: 4)
                            if cms.sites.contains(where: { $0.api == (try? CMSStore.normalize(c.api)) }) {
                                Text("已添加").font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                            } else {
                                Button {
                                    Task {
                                        do {
                                            try await cms.add(name: c.name, api: c.api, adult: c.adult ?? false, origin: "订阅：" + sub.url)
                                            message = "已添加采集站 \(c.name)"
                                        } catch { message = error.localizedDescription }
                                    }
                                } label: { MiniButtonLabel(title: "添加") }
                                    .buttonStyle(PressScale())
                            }
                        }
                        .padding(.vertical, 10).padding(.horizontal, 14)
                        .overlay(alignment: .top) { if idx > 0 { Hairline().padding(.leading, 52) } }
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(CardSlice(first: idx == 0, last: idx == cmsEntries.count - 1).padding(.horizontal, 16))
                    }
                }
            } else {
                DSEmptyState("订阅源已删除", systemImage: "antenna.radiowaves.left.and.right")
                    .padding(.top, 60)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .dsNavigation(subscription?.name.isEmpty == false ? subscription!.name : "订阅详情") {
            HStack(spacing: 6) {
                Button {
                    Task {
                        busy = "refresh"
                        await store.refreshSubscription(subURL)
                        busy = nil
                        message = "已刷新订阅目录"
                    }
                } label: {
                    Group {
                        if busy == "refresh" { DSSpinner(size: 15) }
                        else { Image(systemName: "arrow.clockwise").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(STVTheme.text) }
                    }
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(STVTheme.glass))
                }
                .buttonStyle(PressScale())
                .disabled(busy != nil)

                Button { confirmDelete = true } label: {
                    Image(systemName: "trash").font(.system(size: 14, weight: .semibold)).foregroundStyle(DSTone.danger)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(DSTone.dangerSoft))
                }
                .buttonStyle(PressScale())
            }
        }
        .dsToast($message)
        .overlay { if busy == "prepare" { DSBusyOverlay(label: busyLabel) } }
        .dsConfirm("删除此订阅源？", isPresented: $confirmDelete, message: "仅移除订阅地址，已安装的插件不会受影响。", confirm: "删除") {
            store.removeSubscription(subURL)
            dismiss()
        }
        .sheet(item: $pending) { p in
            PluginConsentSheet(pending: p) { ok in
                pending = nil
                guard ok else { return }
                do {
                    try store.commit(p)
                    message = "已安装 \(p.manifest.name) \(p.manifest.version)"
                } catch { message = error.localizedDescription }
            }
        }
        .sheet(item: $batch) { b in
            PluginBatchConsentSheet(batch: b) { ok in
                batch = nil
                guard ok else { return }
                var installed = 0
                var failures = b.failed
                for p in b.items {
                    do { try store.commit(p); installed += 1 }
                    catch { failures.append("\(p.manifest.name)：\(error.localizedDescription)") }
                }
                message = "已安装 \(installed) 个插件" + (failures.isEmpty ? "" : "；跳过 \(failures.count) 个")
            }
        }
    }

    private func entryRow(_ e: PluginSubscription.Entry, subURL: String) -> some View {
        let pType = e.type.flatMap(PluginType.init(rawValue:)) ?? .video
        let inst = store.plugin(e.id)
        let hasUpd = inst != nil && e.version != nil && PluginManifest.compare(e.version!, inst!.manifest.version) > 0
        let fromOther = inst.flatMap { rec -> String? in
            guard rec.origin != "订阅：" + subURL else { return nil }
            return shortPluginOrigin(rec.origin, subscriptions: store.subscriptions)
        }
        let targetURL = resolvedSubManifestURL(e.manifest, base: subURL)

        return HStack(spacing: 12) {
            IconWell(systemName: pType.iconName, size: 32, corner: 9, tint: pType.tintColor, ground: pType.softColor)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(e.name).font(.system(size: 15, weight: .medium)).foregroundStyle(STVTheme.text).lineLimit(1)
                    if let ver = e.version {
                        Text("v\(ver)").font(.system(size: 11.5)).foregroundStyle(STVTheme.tertiary)
                    }
                    if e.adult ?? true { DSTag(text: "18+") }
                }
                if let fromOther {
                    Text("已由「\(fromOther)」安装 v\(inst?.manifest.version ?? "")")
                        .font(.system(size: 11.5)).foregroundStyle(STVTheme.accentWarm).lineLimit(1)
                } else if let desc = e.description, !desc.isEmpty {
                    Text(desc).font(.system(size: 12)).foregroundStyle(STVTheme.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if hasUpd {
                Button {
                    prepareOne(manifestURL: targetURL, origin: "订阅：" + subURL)
                } label: { MiniButtonLabel(title: "更新 \(e.version ?? "")") }
                    .buttonStyle(PressScale())
            } else if inst != nil {
                Text("已安装").font(.system(size: 12, weight: .medium)).foregroundStyle(STVTheme.tertiary)
            } else {
                Button {
                    prepareOne(manifestURL: targetURL, origin: "订阅：" + subURL)
                } label: { MiniButtonLabel(title: "安装") }
                    .buttonStyle(PressScale())
            }
        }
        .padding(.vertical, 10)
    }

    private func prepareOne(manifestURL: String, origin: String) {
        busyLabel = "正在下载插件…"
        busy = "prepare"; message = nil
        Task {
            do { pending = try await Task.detached { try await PluginInstaller.prepare(manifestURL: manifestURL, origin: origin) }.value }
            catch { message = error.localizedDescription }
            busy = nil
        }
    }

    private func installBatch(_ entries: [PluginSubscription.Entry], subURL: String) {
        let total = entries.count
        busyLabel = "正在下载插件 0/\(total)…"
        busy = "prepare"; message = nil
        Task {
            var preparedByIndex: [Int: PendingInstall] = [:]
            var failuresByIndex: [Int: String] = [:]
            var completed = 0
            await withTaskGroup(of: (Int, Result<PendingInstall, Error>).self) { tg in
                var next = 0
                func enqueue() -> Bool {
                    guard next < entries.count else { return false }
                    let idx = next
                    let e = entries[idx]
                    let targetURL = resolvedSubManifestURL(e.manifest, base: subURL)
                    let origin = "订阅：" + subURL
                    next += 1
                    tg.addTask {
                        do {
                            let p = try await PluginInstaller.prepare(manifestURL: targetURL, origin: origin)
                            return (idx, .success(p))
                        } catch {
                            return (idx, .failure(error))
                        }
                    }
                    return true
                }
                for _ in 0..<6 { if !enqueue() { break } }
                for await (idx, result) in tg {
                    completed += 1
                    busyLabel = "正在下载插件 \(completed)/\(total)…"
                    switch result {
                    case .success(let p): preparedByIndex[idx] = p
                    case .failure(let err): failuresByIndex[idx] = "\(entries[idx].name)：\(err.localizedDescription)"
                    }
                    _ = enqueue()
                }
            }
            let prepared = preparedByIndex.keys.sorted().compactMap { preparedByIndex[$0] }
            let failures = failuresByIndex.keys.sorted().compactMap { failuresByIndex[$0] }
            busy = nil
            if prepared.isEmpty { message = "安装失败：" + (failures.first ?? "未知错误"); return }
            batch = BatchInstall(items: prepared, failed: failures)
        }
    }
}

/// Install / update consent: what the plugin is, which domains it may reach, extra powers, and the diff on update.
struct PluginConsentSheet: View {
    let pending: PendingInstall
    let done: (Bool) -> Void
    private var m: PluginManifest { pending.manifest }

    var body: some View {
        DSSheet(pending.isUpdate ? "更新插件" : "安装插件", onClose: { done(false) }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(m.name).dsFont(19, .bold, relativeTo: .title3).foregroundStyle(STVTheme.text)
                            if m.adult { DSStatus(text: "18+", tone: .warn) }
                        }
                        Text("\(m.type.label) · v\(m.version) · 作者 \(m.author.name)").dsFont(14, relativeTo: .subheadline).foregroundStyle(STVTheme.secondary)
                        if let d = m.description, !d.isEmpty { Text(d).dsFont(14, relativeTo: .subheadline).foregroundStyle(STVTheme.text) }
                        Text("来源：\(pending.origin)").dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                        line(pending.signedBy == nil ? "未签名（无法确认作者身份）" : "已验证作者签名", pending.signedBy == nil ? "exclamationmark.shield" : "checkmark.shield",
                             pending.signedBy == nil ? STVTheme.accentWarm : STVTheme.ok)
                    }
                    .padding(.horizontal, 20)
                    if let diff = pending.diff, pending.isUpdate {
                        DSSection("更新：从 v\(pending.existing?.manifest.version ?? "?") 到 v\(m.version) 的权限变化") {
                            if diff.isEmpty { line("权限没有变化", "checkmark.circle", STVTheme.secondary).dsRow() }
                            ForEach(diff.addedHTTP, id: \.self) { line("新增网络域名 \($0)", "plus.circle", STVTheme.accentWarm).dsRow() }
                            ForEach(diff.addedMedia, id: \.self) { line("新增图片/视频域名 \($0)", "plus.circle", STVTheme.accentWarm).dsRow() }
                            ForEach(diff.removedHTTP + diff.removedMedia, id: \.self) { line("移除 \($0)", "minus.circle", STVTheme.secondary).dsRow() }
                            ForEach(diff.flags, id: \.self) { line($0, $0.hasPrefix("新增") ? "exclamationmark.triangle" : "minus.circle", $0.hasPrefix("新增") ? STVTheme.accentWarm : STVTheme.secondary).dsRow() }
                        }
                    }
                    DSSection("允许访问的网站（只能访问这些域名）") {
                        ForEach(m.httpDomains, id: \.self) { line($0, "globe", STVTheme.text).dsRow() }
                    }
                    if Set(m.mediaDomains) != Set(m.httpDomains) {
                        DSSection("图片 / 视频地址") { ForEach(m.mediaDomains, id: \.self) { line($0, "photo", STVTheme.text).dsRow() } }
                    }
                    DSSection("额外能力", footer: "插件始终不能：eval / 动态代码、访问本机或局域网地址、读取其他插件或系统钥匙串数据。") {
                        capability("Cloudflare 验证（本插件独立的隐藏网页，cookie 不与其他插件共享）", m.allowsCF)
                        capability("插件私有存储（≤1MB）", m.allowsStorage)
                        capability("支持账号登录与云同步（独立 Cookie 容器）", m.allowsLogin)
                        if !m.cookieShareRules.isEmpty {
                            let desc = m.cookieShareRules.map { "\($0.from) → \($0.to.joined(separator: ", "))" }.joined(separator: "；")
                            capability("跨授权域名共享指定登录 Cookie（仅宿主转发，脚本不可读）：\(desc)", true)
                        }
                    }
                    DSSection("脚本") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("实现：\(pending.exported.joined(separator: " · "))").dsFont(13, relativeTo: .footnote).foregroundStyle(STVTheme.text)
                            Text(pending.fileHash).font(.system(.caption2, design: .monospaced)).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                        }
                        .dsRow()
                    }
                }
                .padding(.bottom, 20)
            }
        } footer: {
            DSSheetFooter {
                Button { done(false) } label: { PillButtonPlain(title: "取消") }
                Button { done(true) } label: { PillButtonLabel(title: pending.isUpdate ? "更新" : "安装", expand: true) }
                    .accessibilityIdentifier("plugins.consent.install")
            }
            .buttonStyle(PressScale(scale: 0.98))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plugins.consent")
        .dsSheetChrome([.large])
    }

    private func line(_ t: String, _ icon: String, _ tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(tint).frame(width: 20).accessibilityHidden(true)
            Text(t).dsFont(14, relativeTo: .subheadline).foregroundStyle(tint == STVTheme.text ? STVTheme.text : tint).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func capability(_ t: String, _ on: Bool) -> some View {
        line(t, on ? "checkmark.circle.fill" : "circle", on ? STVTheme.text : STVTheme.tertiary).dsRow()
    }
}

/// One consent prompt for a subscription's "全部安装": every prepared plugin with its origin, signature
/// state and allowed domains, then a single install action.
struct BatchInstall: Identifiable {
    let id = UUID()
    var items: [PendingInstall]
    var failed: [String]
}

struct PluginBatchConsentSheet: View {
    let batch: BatchInstall
    let done: (Bool) -> Void

    var body: some View {
        DSSheet("安装插件（\(batch.items.count) 个）", onClose: { done(false) }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(batch.items) { p in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(p.manifest.name).dsFont(16, .medium).foregroundStyle(STVTheme.text)
                                if p.manifest.adult { DSStatus(text: "18+", tone: .warn) }
                                Spacer(minLength: 0)
                                Text("v\(p.manifest.version)").dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                            }
                            Text("\(p.manifest.type.label) · 作者 \(p.manifest.author.name) · 来源 \(p.origin)")
                                .dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                            Text(p.manifest.httpDomains.joined(separator: " · "))
                                .dsFont(11, relativeTo: .caption2).foregroundStyle(STVTheme.tertiary).lineLimit(2)
                            Text(p.signedBy == nil ? "未签名（无法确认作者身份）" : "已验证作者签名")
                                .dsFont(11, relativeTo: .caption2).foregroundStyle(p.signedBy == nil ? STVTheme.accentWarm : STVTheme.ok)
                        }
                        .dsRow(vertical: 10)
                    }
                    if !batch.failed.isEmpty {
                        Text("以下插件校验失败，将跳过：\n" + batch.failed.joined(separator: "\n"))
                            .dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.accentWarm).padding(.horizontal, 20)
                    }
                    Text("每个插件只能访问上面列出的域名，运行在独立沙箱里：没有 eval、不能访问本机 / 局域网地址，也读不到其他插件的数据。")
                        .dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.tertiary).lineSpacing(3).padding(.horizontal, 20)
                }
                .padding(.bottom, 20)
            }
        } footer: {
            DSSheetFooter {
                Button { done(false) } label: { PillButtonPlain(title: "取消") }
                Button { done(true) } label: { PillButtonLabel(title: "全部安装", expand: true) }
                    .accessibilityIdentifier("plugins.batch.consent.install")
            }
            .buttonStyle(PressScale(scale: 0.98))
        }
        .accessibilityElement(children: .contain)
        .dsSheetChrome([.large])
    }
}

struct PasteSheet: View {
    let done: (String?) -> Void
    @State private var text = ""
    var body: some View {
        DSSheet("粘贴插件", subtitle: "支持 .idjplugin、M3U 频道列表、TVBox JSON 或插件 / 订阅链接", onClose: { done(nil) }) {
            DSTextEditor(placeholder: "粘贴 .idjplugin、M3U 频道列表、TVBox JSON 或插件 / 订阅链接", text: $text, mono: true)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal, 20)
        } footer: {
            DSSheetFooter {
                Button { text = UIPasteboard.general.string ?? "" } label: { PillButtonPlain(title: "从剪贴板") }
                Button { done(text) } label: { PillButtonLabel(title: "下一步", expand: true) }
                    .disabled(text.isEmpty).opacity(text.isEmpty ? 0.4 : 1)
            }
            .buttonStyle(PressScale(scale: 0.98))
        }
        .dsSheetChrome([.large])
    }
}

struct AddCMSSheet: View {
    let done: (String?) -> Void
    @State private var name = ""
    @State private var api = ""
    @State private var adult = false
    @State private var busy = false
    @State private var error: String?
    @ObservedObject private var gate = SourceGate.shared
    var body: some View {
        DSSheet("添加采集站", onClose: { done(nil) }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    DSTextField("名称（可选）", text: $name, icon: "tag")
                    DSTextField("https://…/api.php/provide/vod/", text: $api, icon: "link", id: "cms.api")
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    if gate.unlocked {
                        Toggle(isOn: $adult) { Text("成人内容（隐藏在片源管理之后）").dsFont(15).foregroundStyle(STVTheme.text) }
                            .toggleStyle(DSSwitch()).padding(.vertical, 6)
                    }
                    Text("苹果 CMS v10 采集接口。添加时会请求一次 ?ac=list 验证；http 地址会自动改用 https。")
                        .dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.tertiary).lineSpacing(3)
                    if let error { Text(error).dsFont(13, relativeTo: .footnote).foregroundStyle(DSTone.danger) }
                }
                .padding(.horizontal, 20).padding(.bottom, 12)
            }
        } footer: {
            DSSheetFooter {
                Button(action: add) {
                    ZStack {
                        PillButtonLabel(title: busy ? "" : "添加", expand: true)
                        if busy { DSSpinner(size: 18, tint: STVTheme.onAccent) }
                    }
                }
                .disabled(busy || api.isEmpty).opacity(api.isEmpty ? 0.4 : 1)
            }
            .buttonStyle(PressScale(scale: 0.98))
        }
        .dsSheetChrome([.medium, .large])
    }

    private func add() {
        busy = true; error = nil
        Task {
            do { let s = try await CMSStore.shared.add(name: name, api: api, adult: adult); done("已添加采集站 \(s.name)（\(s.categories.count) 个分类）") }
            catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

/// One installed plugin: switch, account, settings, domains, data, logs, uninstall.
struct PluginDetailView: View {
    let id: String
    @ObservedObject private var store = PluginStore.shared
    @ObservedObject private var accounts = PluginAccountManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newDomain = ""
    @State private var askDomain = false
    @State private var confirmUninstall = false
    @State private var message: String?
    @State private var secretDrafts: [String: String] = [:]
    @State private var verify: URL?
    @State private var showLogin = false

    var body: some View {
        Group {
            if let p = store.plugin(id) { content(p) }
            else { ScrollView { DSEmptyState("插件已卸载", systemImage: "puzzlepiece.extension").padding(.top, 60) } }
        }
        .dsNavigation(store.plugin(id)?.manifest.name ?? "插件")
        .dsToast($message, icon: "checkmark.circle.fill")
    }

    private func content(_ p: InstalledPlugin) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                DSSection {
                    DSToggleRow("启用", isOn: Binding(get: { p.enabled }, set: { store.setEnabled(id, $0) })).accessibilityIdentifier("plugin.enabled")
                    if let r = p.disabledReason { Text(r).dsFont(13, relativeTo: .footnote).foregroundStyle(STVTheme.accentWarm).dsRow() }
                    DSRow("版本", value: p.manifest.version)
                    DSRow("类型", value: p.manifest.type.label + (p.manifest.adult ? " · 18+" : ""))
                    DSRow("作者", value: p.manifest.author.name)
                    DSRow("来源", value: p.origin)
                    DSRow("签名", value: p.publicKey == nil ? "未签名" : "已固定作者公钥")
                }
                if p.manifest.allowsLogin {
                    DSSection("账号与云同步", footer: "登录会话仅保存在本插件独立容器内，不与其他插件共享。", separatorInset: 58) {
                        if let prof = accounts.profile(for: id) {
                            HStack(spacing: 12) {
                                if !prof.avatarUrl.isEmpty {
                                    CoverView(url: prof.avatarUrl, corner: 20, maxPixelSize: CoverPixels.thumb).frame(width: 40, height: 40)
                                } else {
                                    Circle().fill(STVTheme.accentSoft).frame(width: 40, height: 40)
                                        .overlay(Text(String(prof.nickname.prefix(1))).font(.subheadline.weight(.bold)).foregroundStyle(STVTheme.accent))
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(prof.nickname).dsFont(16, .semibold).foregroundStyle(STVTheme.text).lineLimit(1)
                                    Text(accounts.lastSyncNote[id] ?? (prof.subtitle.isEmpty ? "已登录，支持云端同步" : prof.subtitle))
                                        .dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary).lineLimit(2)
                                }
                                Spacer(minLength: 0)
                            }
                            .dsRow()
                            DSRow(accounts.syncing.contains(id) ? "正在同步…" : "立即同步历史与收藏", icon: "arrow.triangle.2.circlepath") {
                                Task {
                                    await accounts.syncAccount(id, force: true)
                                    message = accounts.lastSyncNote[id] ?? "同步完成"
                                }
                            }
                            DSRow("退出账号", icon: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                Task {
                                    await accounts.logout(id)
                                    message = "已退出 \(p.manifest.name) 账号"
                                }
                            }
                        } else {
                            DSRow("登录 \(p.manifest.name) 账号", icon: accounts.supportsQrLogin(id) ? "qrcode.viewfinder" : "person.crop.circle",
                                  subtitle: accounts.supportsQrLogin(id) ? "支持扫码登录与云端进度/收藏同步" : "在独立浏览器中登录", chevron: true) {
                                showLogin = true
                            }
                            if accounts.supportsQrLogin(id), let u = accounts.loginURL(for: id) {
                                DSRow("使用网页登录（备用）", icon: "safari", chevron: true) { verify = u }
                            }
                        }
                    }
                    .task { if accounts.isLoggedIn(id) { _ = await accounts.refreshProfile(id, pullAfter: false) } }
                }
                if let settings = p.manifest.settings, !settings.isEmpty {
                    DSSection("设置") { ForEach(settings) { s in settingRow(p, s) } }
                }
                DSSection("可访问的域名", footer: "站点换了新镜像时，可以在这里手动授权新域名（只允许 example.com 或 *.example.com）。") {
                    ForEach(p.manifest.httpDomains, id: \.self) { DSRow($0, icon: "globe") }
                    ForEach(p.extraDomains, id: \.self) { d in
                        DSRow(title: d, icon: "globe.badge.chevron.backward", subtitle: "你添加的") {
                            Button { store.removeDomain(id, d) } label: { MiniButtonLabel(title: "移除", tint: DSTone.danger, ground: DSTone.dangerSoft) }.buttonStyle(PressScale())
                        }
                    }
                    DSRow("添加域名…", icon: "plus") { newDomain = ""; askDomain = true }
                }
                DSSection("数据", separatorInset: 58) {
                    if (p.manifest.allowsCF || p.manifest.allowsLogin),
                       let u = accounts.loginURL(for: id) ?? p.manifest.httpDomains.first(where: { !$0.hasPrefix("*") }).flatMap({ URL(string: "https://\($0)/") }) {
                        DSRow("打开验证 / 网页登录页", icon: "shield", chevron: true) { verify = u }
                    }
                    DSRow("清除 cookie 与存储", icon: "eraser") { store.clearData(id); message = "已清除" }
                    NavigationLink { PluginLogView(id: id) } label: { DSRowLabel(title: "运行日志", icon: "text.alignleft", chevron: true).dsRow() }
                        .buttonStyle(DSRowPress()).accessibilityIdentifier("plugin.logs")
                }
                DSSection { DSRow("卸载插件", icon: "trash", role: .destructive) { confirmUninstall = true } }
            }
            .padding(.top, 4).padding(.bottom, 32)
        }
        .dsDialog("授权新域名", isPresented: $askDomain, message: "插件之后可以访问这个域名（包括图片）。只在你信任这个插件时授权。") {
            [.cancel(), .primary("授权", disabled: { newDomain.isEmpty }) { message = store.addDomain(id, newDomain.lowercased()) ? "已授权 \(newDomain)" : "域名格式不对" }]
        } extra: {
            DSTextField("mirror.example.com", text: $newDomain, icon: "globe").textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
        }
        .dsConfirm("卸载插件？", isPresented: $confirmUninstall, message: "卸载后会删除脚本、设置、cookie 和存储。", confirm: "卸载") { store.uninstall(id); dismiss() }
        .sheet(isPresented: $showLogin) {
            PluginLoginSheet(pluginID: id) {
                if let prof = accounts.profile(for: id) { message = "已登录：\(prof.nickname)" }
            }
        }
        .sheet(item: Binding(get: { verify.map(VerifyTarget.init) }, set: { verify = $0?.url })) { t in
            PluginVerifySheet(pluginID: id, url: t.url, allowOAuthRedirects: p.manifest.allowsLogin) {
                verify = nil
                Task {
                    await store.importWebCookies(id)
                    if p.manifest.allowsLogin {
                        if let prof = await accounts.refreshProfile(id, pullAfter: true) {
                            message = "已登录：\(prof.nickname)"
                        } else {
                            message = "已同步网页 Cookie，未检测到账号资料（若未登录请重新打开完成登录）"
                        }
                    }
                }
            }
        }
    }

    private struct VerifyTarget: Identifiable { let url: URL; var id: String { url.absoluteString } }

    @ViewBuilder private func settingRow(_ p: InstalledPlugin, _ s: PluginManifest.Setting) -> some View {
        switch s.type {
        case "select":
            DSPicker(s.name, options: s.options ?? [], selection: Binding(get: { p.settings[s.key] ?? s.default ?? "" }, set: { store.setSetting(id, s.key, $0) }), style: .row) { $0 }
        case "secret":
            HStack(spacing: 10) {
                DSTextField(s.name + (PluginSecrets.get(id, s.key) == nil ? "" : "（已保存）"), text: Binding(get: { secretDrafts[s.key] ?? "" }, set: { secretDrafts[s.key] = $0 }), secure: true)
                Button { store.setSetting(id, s.key, secretDrafts[s.key] ?? ""); secretDrafts[s.key] = nil; message = "已保存到钥匙串（插件只看到占位符）" } label: { MiniButtonLabel(title: "保存") }
                    .buttonStyle(PressScale())
            }
            .dsRow()
        default:
            VStack(alignment: .leading, spacing: 8) {
                Text(s.name).dsFont(13, relativeTo: .footnote).foregroundStyle(STVTheme.secondary)
                DSTextField(s.name, text: Binding(get: { p.settings[s.key] ?? s.default ?? "" }, set: { store.setSetting(id, s.key, $0) }))
            }
            .dsRow()
        }
    }
}

struct PluginLogView: View {
    let id: String
    @State private var lines: [String] = []
    @State private var message: String?
    @State private var confirmClear = false
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if lines.isEmpty { DSEmptyState("暂无日志", systemImage: "text.alignleft") }
                ForEach(Array(lines.enumerated().reversed()), id: \.offset) { _, l in
                    Text(l).font(.system(.caption2, design: .monospaced)).foregroundStyle(STVTheme.text).textSelection(.enabled)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 32)
        }
        .dsNavigation("运行日志") {
            HStack(spacing: 4) {
                if !lines.isEmpty {
                    DSBarButton(systemName: "trash") { confirmClear = true }.accessibilityLabel("清空日志")
                }
                DSBarButton(systemName: "doc.on.doc") { UIPasteboard.general.string = lines.joined(separator: "\n"); message = "已复制" }.accessibilityLabel("复制")
            }
        }
        .dsConfirm("清空运行日志？", isPresented: $confirmClear, message: "仅删除该插件已保存的运行日志记录，不影响插件配置与数据。", confirm: "清空日志") {
            PluginLog.clear(id)
            lines = []
            message = "已清空日志"
        }
        .dsToast($message, icon: "checkmark.circle.fill")
        .task { lines = PluginLog.lines(id) }
        .onReceive(NotificationCenter.default.publisher(for: PluginLog.changed)) { _ in lines = PluginLog.lines(id) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plugin.logview")
    }
}

/// Universal login sheet for ANY idj1 plugin declaring `permissions.login: true`.
/// Uses QR flow when plugin exports `authQrStart`/`authQrPoll`, or isolated WebView `loginUrl` otherwise.
struct PluginLoginSheet: View {
    let pluginID: String
    var onLoggedIn: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var accounts = PluginAccountManager.shared
    @State private var qrSession: PluginQrSession?
    @State private var qrImage: UIImage?
    @State private var statusText = "正在获取登录二维码…"
    @State private var expired = false
    @State private var loading = false
    @State private var errorText: String?
    @State private var useWebView = false
    @State private var useManualCookie = false
    @State private var manualCookie = ""
    @State private var savingCookie = false
    @State private var toast: String?
    @State private var generation = 0

    private var pluginName: String { PluginStore.snapshot(pluginID)?.manifest.name ?? "插件" }
    private var musicKind: MusicSourceKind? {
        guard PluginStore.snapshot(pluginID)?.manifest.type == .music else { return nil }
        return MusicSourceKind.fromPluginID(pluginID)
    }
    private var supportsQr: Bool { accounts.supportsQrLogin(pluginID) }
    private var webURL: URL? { accounts.loginURL(for: pluginID) }

    var body: some View {
        Group {
            if let kind = musicKind {
                MusicSourceLoginSheet(pluginID: pluginID, kind: kind) { _ in
                    onLoggedIn()
                }
            } else if useManualCookie {
                manualCookieBody
            } else if useWebView || !supportsQr, let url = webURL {
                PluginVerifySheet(pluginID: pluginID, url: url, allowOAuthRedirects: true) {
                    Task {
                        await PluginStore.shared.importWebCookies(pluginID)
                        let prof = await accounts.refreshProfile(pluginID, pullAfter: true)
                        if prof != nil {
                            onLoggedIn()
                            dismiss()
                        } else if supportsQr {
                            useWebView = false
                            toast = "未检测到有效登录态，请确认网页已完成登录或改用扫码"
                        } else {
                            toast = "已保存网页 Cookie，但未识别到账号资料"
                            dismiss()
                        }
                    }
                }
            } else {
                qrBody
            }
        }
        .dsToast($toast, icon: "checkmark.circle.fill")
    }

    private var manualCookieBody: some View {
        DSSheet("\(pluginName) Cookie 登录", subtitle: "粘贴浏览器登录后复制的 Cookie（支持 k=v; 文本或 JSON）", onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 14) {
                TextEditor(text: $manualCookie)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(height: 150)
                    .padding(8)
                    .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(STVTheme.hairline, lineWidth: 0.6))
                Button {
                    Task { await submitManualCookie() }
                } label: {
                    ZStack {
                        PillButtonLabel(title: savingCookie ? "" : "保存并验证 Cookie", tone: .accent, expand: true)
                        if savingCookie { DSSpinner(size: 18, tint: STVTheme.onAccent) }
                    }
                }
                .buttonStyle(PressScale(scale: 0.98))
                .disabled(savingCookie || manualCookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                HStack(spacing: 16) {
                    if supportsQr {
                        Button("改用扫码登录") { useManualCookie = false; useWebView = false }
                            .dsFont(13, .medium, relativeTo: .footnote)
                            .foregroundStyle(STVTheme.accent)
                            .buttonStyle(.plain)
                    }
                    if webURL != nil {
                        Button("改用网页登录") { useManualCookie = false; useWebView = true }
                            .dsFont(13, .medium, relativeTo: .footnote)
                            .foregroundStyle(STVTheme.secondary)
                            .buttonStyle(.plain)
                    }
                }
                Spacer()
            }
            .padding(20)
        }
        .dsSheetChrome([.medium, .large])
    }

    private func submitManualCookie() async {
        savingCookie = true
        defer { savingCookie = false }
        let count = PluginStore.shared.importManualCookies(pluginID, rawCookie: manualCookie)
        guard count > 0 else {
            toast = "未解析出有效 Cookie，请检查格式"
            return
        }
        let prof = await accounts.refreshProfile(pluginID, pullAfter: true)
        if prof == nil {
            accounts.setFallbackProfile(pluginID, nickname: "\(pluginName)（已导入会话）", subtitle: "已导入 \(count) 条 Cookie")
        }
        onLoggedIn()
        dismiss()
    }

    private var qrBody: some View {
        DSSheet("\(pluginName) 登录", subtitle: "使用对应官方 App 扫码确认", onClose: { dismiss() }) {
            ScrollView {
                VStack(spacing: 18) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 236, height: 236)
                            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                        if let img = qrImage {
                            Image(uiImage: img)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 208, height: 208)
                                .opacity(expired ? 0.25 : 1)
                        } else if loading {
                            DSSpinner(size: 28)
                        } else {
                            Image(systemName: "qrcode")
                                .font(.system(size: 48))
                                .foregroundStyle(STVTheme.tertiary)
                        }
                        if expired {
                            Button { Task { await startQr() } } label: {
                                PillButtonLabel(title: "刷新二维码", small: true)
                            }
                            .buttonStyle(PressScale())
                        }
                    }
                    .padding(.top, 12)

                    Text(errorText ?? statusText)
                        .dsFont(14, .medium, relativeTo: .subheadline)
                        .foregroundStyle(errorText != nil ? DSTone.danger : STVTheme.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    HStack(spacing: 12) {
                        if let img = qrImage, !expired {
                            Button {
                                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                                toast = "二维码已保存到相册"
                            } label: { PillButtonPlain(title: "保存相册") }
                            .buttonStyle(PressScale())
                        }
                        Button { Task { await startQr() } } label: {
                            PillButtonPlain(title: "刷新")
                        }
                        .buttonStyle(PressScale())
                        .disabled(loading)
                    }

                    HStack(spacing: 16) {
                        if webURL != nil {
                            Button { useWebView = true } label: {
                                Text("改用网页登录")
                                    .dsFont(13, .medium, relativeTo: .footnote)
                                    .foregroundStyle(STVTheme.accent)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                        }
                        Button { useManualCookie = true } label: {
                            Text("手动导入 Cookie")
                                .dsFont(13, .medium, relativeTo: .footnote)
                                .foregroundStyle(STVTheme.secondary)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("登录 Cookie 仅保存在本插件的独立沙箱中，用于云端观看历史与收藏同步。")
                        .dsFont(12, relativeTo: .caption)
                        .foregroundStyle(STVTheme.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 24)
            }
        }
        .dsSheetChrome([.medium, .large])
        .task(id: generation) {
            guard supportsQr, !useWebView else { return }
            await runQrFlow()
        }
    }

    private func startQr() async {
        generation += 1
    }

    private func runQrFlow() async {
        loading = true
        expired = false
        errorText = nil
        statusText = "正在获取登录二维码…"
        qrImage = nil
        qrSession = nil
        do {
            let s = try await accounts.startQrLogin(pluginID)
            guard !Task.isCancelled else { return }
            qrSession = s
            qrImage = Self.makeQRImage(base64: s.qrImageBase64, url: s.qrUrl)
            statusText = "请扫码并在手机上确认登录"
            loading = false
            let deadline = Date().addingTimeInterval(TimeInterval(s.expiresIn))
            while !Task.isCancelled && Date() < deadline {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                let st = await accounts.pollQrLogin(s)
                switch st {
                case .waiting:
                    statusText = "请扫码并在手机上确认登录"
                case .scanned:
                    statusText = "已扫码，请在手机上点击确认…"
                case .confirmed:
                    statusText = "登录成功，正在同步账号信息…"
                    _ = await accounts.refreshProfile(pluginID, pullAfter: true)
                    onLoggedIn()
                    dismiss()
                    return
                case .expired:
                    expired = true
                    statusText = "二维码已过期，请点击刷新"
                    return
                case .failed(let msg):
                    statusText = msg
                }
            }
            if !Task.isCancelled {
                expired = true
                statusText = "二维码已过期，请点击刷新"
            }
        } catch {
            loading = false
            errorText = error.localizedDescription
        }
    }

    private static func makeQRImage(base64: String?, url: String?) -> UIImage? {
        if let b64 = base64, let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), let img = UIImage(data: data) {
            return img
        }
        guard let url, !url.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.utf8)
        filter.correctionLevel = "M"
        guard let out = filter.outputImage else { return nil }
        let scaled = out.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
