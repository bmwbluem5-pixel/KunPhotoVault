import Foundation
import ImageIO
import UniformTypeIdentifiers

// 這個檔案同時編進主 App 與 Share Extension，只能用 App Extension 允許的 API（不可用 UIApplication.shared）。

// MARK: - 媒體格式（純邏輯，可單測）

// MARK: - 匯入錯誤（相簿匯入與 Share Extension 共用，可單測）

enum VaultImportError: Error, Equatable {
    case unsupportedFormat
    case unreadable
    case diskFull
    case writeFailed
    case directoryUnavailable

    var localizedMessage: String {
        switch self {
        case .unsupportedFormat: return "格式不支援"
        case .unreadable: return "讀取失敗"
        case .diskFull: return "空間不足"
        case .writeFailed: return "寫入失敗"
        case .directoryUnavailable: return "無法建立資料夾"
        }
    }

    /// 依系統錯誤判斷是不是磁碟已滿（含底層的 POSIX ENOSPC）
    static func isDiskFull(_ error: Error) -> Bool {
        isDiskFull(error as NSError, depth: 0)
    }

    private static func isDiskFull(_ ns: NSError, depth: Int) -> Bool {
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError { return true }
        if ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC) { return true }
        if depth >= 4 { return false }
        if let inner = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isDiskFull(inner, depth: depth + 1)
        }
        return false
    }

    static func fromWrite(_ error: Error) -> VaultImportError {
        isDiskFull(error) ? .diskFull : .writeFailed
    }
}

enum ImportFailureSummary {
    /// 依失敗原因彙總中文說明。已成功的檔案會保留。
    static func message(total: Int, failures: [VaultImportError]) -> String {
        guard !failures.isEmpty else { return "" }
        let success = max(0, total - failures.count)
        var parts: [String] = []
        let disk = failures.filter { $0 == .diskFull }.count
        let format = failures.filter { $0 == .unsupportedFormat || $0 == .unreadable }.count
        let write = failures.filter { $0 == .writeFailed || $0 == .directoryUnavailable }.count
        if disk > 0 { parts.append("\(disk) 個因空間不足") }
        if format > 0 { parts.append("\(format) 個因格式不支援或讀取失敗") }
        if write > 0 { parts.append("\(write) 個因寫入失敗") }
        let reason = parts.joined(separator: "，")
        if success > 0 {
            return "有 \(failures.count) 個項目無法匯入（\(reason)），其餘 \(success) 個已成功匯入。"
        }
        return "全部 \(total) 個項目都無法匯入（\(reason)）。"
    }
}

enum VaultFormats {
    /// 照片：1.0 匯入的都是 jpg；1.1 起保存原始 HEIC／HEIF／JPEG／PNG
    static let photoExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png"]
    /// 影片：保存原始 mov／mp4／m4v
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]
    static let mediaExtensions: Set<String> = photoExtensions.union(videoExtensions)

    static func isMediaFile(_ url: URL) -> Bool {
        mediaExtensions.contains(url.pathExtension.lowercased())
    }

    static func isVideo(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }

    /// HEIC／HEIF 分享到某些 App 可能不相容，提供「轉成 JPEG 分享」選項
    static func isHEIF(_ url: URL) -> Bool {
        ["heic", "heif"].contains(url.pathExtension.lowercased())
    }

    /// 影像格式（UTType identifier）對應副檔名。只有這四種會「原檔照存」。
    static func originalImageExtension(forTypeIdentifier identifier: String) -> String? {
        guard let type = UTType(identifier) else { return nil }
        if type.conforms(to: .heic) { return "heic" }
        if type.conforms(to: .heif) { return "heif" }
        if type.conforms(to: .jpeg) { return "jpg" }
        if type.conforms(to: .png) { return "png" }
        return nil
    }

    /// 影片副檔名：保留 mov／mp4／m4v，其他依 UTType 判斷，最後退回 mov
    static func videoExtension(for fileURL: URL) -> String {
        let ext = fileURL.pathExtension.lowercased()
        if videoExtensions.contains(ext) { return ext }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .mpeg4Movie) { return "mp4" }
            if type.conforms(to: .appleProtectedMPEG4Video) { return "m4v" }
            if let m4v = UTType("com.apple.m4v-video"), type.conforms(to: m4v) { return "m4v" }
        }
        return "mov"
    }

    /// 把影像原檔照存成 UUID.副檔名；不支援的格式才轉成 JPEG（保留中繼資料與方向）。
    /// 來源可以是檔案（Share Extension）或記憶體中的 Data（相簿匯入，一次一張）。
    static func ensureDirectory(_ directory: URL) -> VaultImportError? {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue {
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return nil
        } catch {
            return VaultImportError.fromWrite(error) == .diskFull ? .diskFull : .directoryUnavailable
        }
    }

    static func storeOriginalImage(source: CGImageSource, originalData: Data?, originalFile: URL?, into directory: URL) -> URL? {
        (try? storeOriginalImageResult(source: source, originalData: originalData, originalFile: originalFile, into: directory).get())
    }

    static func storeOriginalImageResult(source: CGImageSource, originalData: Data?, originalFile: URL?, into directory: URL) -> Result<URL, VaultImportError> {
        if let dirError = ensureDirectory(directory) { return .failure(dirError) }
        guard CGImageSourceGetCount(source) > 0, let sourceType = CGImageSourceGetType(source) else {
            return .failure(.unreadable)
        }
        let typeIdentifier = sourceType as String
        let fm = FileManager.default
        if let ext = originalImageExtension(forTypeIdentifier: typeIdentifier) {
            let target = directory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            do {
                if let data = originalData {
                    try data.write(to: target, options: [.atomic])
                } else if let file = originalFile {
                    try fm.copyItem(at: file, to: target)
                } else {
                    return .failure(.unreadable)
                }
                return .success(target)
            } catch {
                try? fm.removeItem(at: target)
                return .failure(VaultImportError.fromWrite(error))
            }
        }
        // 少見格式：轉成 JPEG。轉檔本身失敗算格式不支援；寫入失敗才是空間／寫入問題
        let target = directory.appendingPathComponent("\(UUID().uuidString).jpg")
        guard let url = writeJPEG(from: source, to: target) else {
            try? FileManager.default.removeItem(at: target)
            if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: directory.path),
               let free = attrs[.systemFreeSize] as? NSNumber, free.int64Value < 64 * 1024 {
                return .failure(.diskFull)
            }
            // 來源其實能解碼（writeJPEG 已確認有 frame），多半是寫入失敗
            return .failure(.writeFailed)
        }
        return .success(url)
    }

    /// 以 ImageIO 轉成 JPEG，CGImageDestinationAddImageFromSource 會一併帶上 EXIF 與方向
    static func writeJPEG(from source: CGImageSource, to target: URL, quality: Double = 0.9) -> URL? {
        guard CGImageSourceGetCount(source) > 0,
              let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImageFromSource(destination, source, 0, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? target : nil
    }
}

// MARK: - 「分享」收件匣（App Group 共用容器）
//
// 系統「照片」App 的分享選單 → Share Extension 把原檔存進 App Group 的 ShareInbox/，
// 主 App 每次啟動或回到前景時，把收件匣裡的檔案「移動」到保險庫根目錄。
// 這樣 1.0 使用者原本在 Documents/VaultPhotos 的照片完全不用搬移，也不會遺失。

enum ShareInbox {
    static let appGroupID = "group.com.kunhua.KunPhotoVault"
    /// 寫入中的檔案先用這個副檔名，完成後才改名，主 App 不會搬到寫一半的檔案
    static let partialSuffix = "partial"

    /// App Group 未設定（例如描述檔還沒有 App Groups 權限）時回傳 nil，功能自動停用，不會閃退
    static func inboxURL() -> URL? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            return nil
        }
        let inbox = container.appendingPathComponent("ShareInbox", isDirectory: true)
        if !FileManager.default.fileExists(atPath: inbox.path) {
            try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        }
        return inbox
    }

    // MARK: Share Extension 端：存入收件匣

    /// 存一個分享項目。影片與照片都以檔案方式複製，不整包讀進記憶體（Extension 記憶體上限很低）。
    static func save(provider: NSItemProvider, into inbox: URL) async -> Bool {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        let isImage = types.contains { $0.conforms(to: .image) }
        let movieType = types.first { $0.conforms(to: .movie) }
        if let movieType = movieType, !isImage {
            return await loadFile(provider, typeIdentifier: movieType.identifier) { file in
                storeVideo(from: file, into: inbox)
            }
        }
        // 原況照片（Live Photo）也會走這裡，只存靜態照片
        guard let imageType = types.first(where: { $0.conforms(to: .image) }) else { return false }
        let savedFromFile = await loadFile(provider, typeIdentifier: imageType.identifier) { file in
            storeImage(from: file, into: inbox)
        }
        if savedFromFile { return true }
        // 有些來源只提供 Data（例如截圖編輯器），單張照片才用這條路
        return await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: imageType.identifier) { data, _ in
                guard let data = data else {
                    continuation.resume(returning: false)
                    return
                }
                continuation.resume(returning: storeImage(data: data, into: inbox))
            }
        }
    }

    /// loadFileRepresentation 給的暫存檔只在 callback 內有效，所以在 callback 裡同步複製
    private static func loadFile(_ provider: NSItemProvider, typeIdentifier: String, handler: @escaping (URL) -> Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                guard let url = url else {
                    continuation.resume(returning: false)
                    return
                }
                continuation.resume(returning: handler(url))
            }
        }
    }

    /// 先寫到 UUID.ext.partial 再改名成 UUID.ext
    private static func finalize(_ partial: URL) -> Bool {
        let final = partial.deletingPathExtension()
        do {
            try FileManager.default.moveItem(at: partial, to: final)
            return true
        } catch {
            try? FileManager.default.removeItem(at: partial)
            return false
        }
    }

    static func storeVideo(from file: URL, into inbox: URL) -> Bool {
        let partial = inbox.appendingPathComponent("\(UUID().uuidString).\(VaultFormats.videoExtension(for: file)).\(partialSuffix)")
        do {
            try FileManager.default.copyItem(at: file, to: partial)
        } catch {
            return false
        }
        return finalize(partial)
    }

    static func storeImage(from file: URL, into inbox: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return false }
        return storeImage(source: source, data: nil, file: file, inbox: inbox)
    }

    static func storeImage(data: Data, into inbox: URL) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return storeImage(source: source, data: data, file: nil, inbox: inbox)
    }

    private static func storeImage(source: CGImageSource, data: Data?, file: URL?, inbox: URL) -> Bool {
        // 先存到暫存子資料夾，再以 .partial 改名流程放進收件匣
        let staging = inbox.appendingPathComponent(".staging", isDirectory: true)
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        guard let stored = VaultFormats.storeOriginalImage(source: source, originalData: data, originalFile: file, into: staging) else {
            return false
        }
        let partial = inbox.appendingPathComponent(stored.lastPathComponent + "." + partialSuffix)
        do {
            try FileManager.default.moveItem(at: stored, to: partial)
        } catch {
            try? FileManager.default.removeItem(at: stored)
            return false
        }
        return finalize(partial)
    }

    // MARK: 主 App 端：把收件匣搬進保險庫

    /// 回傳搬進 destination 的檔案數。只搬已完成（非 .partial、非隱藏）的照片／影片檔。
    /// 永不遺失：同一磁碟區先用 moveItem（系統層級的改名，原子操作，不會有一半的狀態）；
    /// 若改名失敗，改用「複製 → 核對大小 → 才刪收件匣原檔」，核對不過就刪掉複本、原檔留在收件匣下次再試。
    /// 收件匣中已完成、等待搬入的照片／影片數（試用到期未買斷時，檔案先留在收件匣，不會遺失）
    static func pendingCount() -> Int {
        guard let inbox = inboxURL(),
              let files = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return 0
        }
        return files.filter { VaultFormats.isMediaFile($0) }.count
    }

    static func drain(into destination: URL) -> Int {
        guard let inbox = inboxURL() else { return 0 }
        cleanupStale(in: inbox)
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else {
            return 0
        }
        var moved = 0
        for file in files where VaultFormats.isMediaFile(file) {
            var target = destination.appendingPathComponent(file.lastPathComponent)
            if fm.fileExists(atPath: target.path) {
                target = destination.appendingPathComponent("\(UUID().uuidString).\(file.pathExtension.lowercased())")
            }
            if transferSafely(file, to: target) { moved += 1 }
        }
        return moved
    }

    static func fileSize(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
    }

    /// 把 source 安全地放到 target；成功才回傳 true。任何失敗都保證 source 仍在原處。
    static func transferSafely(_ source: URL, to target: URL) -> Bool {
        let fm = FileManager.default
        guard let originalSize = fileSize(source) else { return false }
        do {
            try fm.moveItem(at: source, to: target)
            if fileSize(target) == originalSize { return true }
            // 理論上不會發生；保守處理：放回收件匣
            try? fm.moveItem(at: target, to: source)
            return false
        } catch {
            // 改名失敗（例如跨磁碟區）：複製 → 核對 → 刪原檔
            do {
                try fm.copyItem(at: source, to: target)
            } catch {
                try? fm.removeItem(at: target)
                return false
            }
            guard fileSize(target) == originalSize else {
                try? fm.removeItem(at: target)
                return false
            }
            try? fm.removeItem(at: source)
            return true
        }
    }

    /// 清掉超過 1 天還沒完成的暫存檔（Extension 被系統中止時可能留下）
    static func cleanupStale(in inbox: URL, olderThan age: TimeInterval = 24 * 60 * 60) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-age)
        var candidates: [URL] = []
        if let files = try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil, options: []) {
            candidates += files.filter { $0.pathExtension == partialSuffix }
        }
        let staging = inbox.appendingPathComponent(".staging", isDirectory: true)
        if let files = try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil, options: []) {
            candidates += files
        }
        for file in candidates {
            if let modified = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date, modified < cutoff {
                try? fm.removeItem(at: file)
            }
        }
    }
}
