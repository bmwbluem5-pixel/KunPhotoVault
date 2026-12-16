import SwiftUI
import PhotosUI
import UIKit
import ImageIO
import AVFoundation
import AVKit
import UniformTypeIdentifiers

/// 使用者看得到的 App 名稱（內部 Bundle ID／Target／資料夾路徑維持 KunPhotoVault，不可更動）
let appDisplayName = "相片保險庫"

// MARK: - 網格密度（捏合縮放，純邏輯可單測）

enum GridDensity {
    /// 由疏到密；3 欄約為大圖，10 欄在一個畫面可顯示 50 格以上
    static let levels = [3, 4, 5, 7, 10]
    static let defaultColumns = 4
    /// 每跨過一次這個倍率就切一層。大於 1 是放大（格子變大、欄數變少）
    static let stepThreshold: CGFloat = 1.25

    static func nearest(_ columns: Int) -> Int {
        levels.min(by: { abs($0 - columns) < abs($1 - columns) }) ?? defaultColumns
    }

    static func index(of columns: Int) -> Int {
        levels.firstIndex(of: nearest(columns)) ?? 1
    }

    /// 依捏合倍率，從起始欄數對到最接近的密度階層
    static func columnCount(from current: Int, magnification: CGFloat, stepThreshold: CGFloat = stepThreshold) -> Int {
        let safeMag = max(Double(magnification), 0.01)
        let steps = (log(safeMag) / log(Double(stepThreshold))).rounded()
        let newIndex = min(max(index(of: current) - Int(steps), 0), levels.count - 1)
        return levels[newIndex]
    }

    static func spacing(for columns: Int) -> CGFloat {
        nearest(columns) >= 7 ? 2 : 4
    }

    /// 縮圖最大邊長（像素），配合格子大小與 @3x，避免密格載入過大圖
    static func thumbnailMaxPixel(for columns: Int) -> CGFloat {
        switch nearest(columns) {
        case 3: return 400
        case 4: return 320
        case 5: return 240
        case 7: return 160
        default: return 120
        }
    }

    static func folderIconSize(for columns: Int) -> CGFloat {
        switch nearest(columns) {
        case 3: return 36
        case 4: return 32
        case 5: return 26
        case 7: return 18
        default: return 14
        }
    }

    static func showsFolderName(_ columns: Int) -> Bool {
        nearest(columns) <= 5
    }

    static func badgeSize(for columns: Int) -> CGFloat {
        nearest(columns) >= 7 ? 16 : 22
    }
}

// MARK: - 全螢幕下滑關閉（純邏輯可單測）

enum ScreenSafeArea {
    /// 目前視窗上方安全距離（瀏海／Dynamic Island／橫向狀態列）。讀不到時用 47（Island 常見值），至少 16。
    static func topInset() -> CGFloat {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        let top = window?.safeAreaInsets.top ?? 47
        return max(top, 16)
        #else
        return 47
        #endif
    }
}

enum FullScreenDismiss {
    /// 下滑距離超過這個值就關閉（點）
    static let distanceThreshold: CGFloat = 140
    /// 預測終點夠遠，且已有基本位移，視為快掃關閉
    static let predictedThreshold: CGFloat = 280
    static let minimumFlickTranslation: CGFloat = 40
    static let fadeDistance: CGFloat = 320

    /// 只認向下滑；向上或水平為主時不關閉
    static func shouldDismiss(translationY: CGFloat, predictedEndY: CGFloat, translationX: CGFloat = 0) -> Bool {
        guard translationY > 0 else { return false }
        if abs(translationX) > translationY && translationY < distanceThreshold {
            return false
        }
        if translationY >= distanceThreshold { return true }
        if predictedEndY >= predictedThreshold && translationY >= minimumFlickTranslation { return true }
        return false
    }

    static func backgroundOpacity(translationY: CGFloat, fadeDistance: CGFloat = fadeDistance) -> Double {
        let y = max(translationY, 0)
        return Double(max(0, 1 - y / fadeDistance))
    }
}

// MARK: - 放大時要載入多清楚的圖（純邏輯可單測）

enum ZoomResolution {
    /// 一般顯示用的最長邊（像素）
    static let basePixel: CGFloat = 3072
    /// 放大時的階層：只在需要時往上換一層，避免每次捏合都重新解碼；最高 6144（約 113 MB），只給目前這一頁
    static let levels: [CGFloat] = [4096, 6144]

    /// 回傳應該載入的最長邊；不需要換更清楚的圖時回傳 nil
    /// - fittedLongestPoints: 1 倍時照片在畫面上的最長邊（點）
    /// - displayScale: 螢幕倍率（@3x = 3）
    /// - zoomScale: 目前放大倍率
    /// - loadedPixel: 目前已載入圖片的最長邊（像素）
    /// - originalPixel: 原圖最長邊（像素）
    static func targetPixel(fittedLongestPoints: CGFloat, displayScale: CGFloat, zoomScale: CGFloat,
                            loadedPixel: CGFloat, originalPixel: CGFloat) -> CGFloat? {
        guard zoomScale > 1.01, originalPixel > loadedPixel * 1.05 else { return nil }
        let needed = fittedLongestPoints * displayScale * zoomScale
        guard needed > loadedPixel * 1.15 else { return nil }
        let level = levels.first(where: { $0 >= needed }) ?? levels[levels.count - 1]
        let target = min(level, originalPixel)
        return target > loadedPixel * 1.05 ? target : nil
    }
}

// MARK: - 全螢幕刪除後的清單與選取（純邏輯可單測）

enum PagerDeletion {
    static func remaining<T>(after index: Int, in items: [T]) -> [T] {
        guard items.indices.contains(index) else { return items }
        var copy = items
        copy.remove(at: index)
        return copy
    }

    /// 刪除 index 那一項後要顯示哪一項：原位置的下一項；刪的是最後一項就顯示新的最後一項；清單空了回傳 nil
    static func nextSelection<T>(afterDeleting index: Int, remaining: [T]) -> T? {
        guard !remaining.isEmpty else { return nil }
        return remaining[min(max(index, 0), remaining.count - 1)]
    }
}

// MARK: - 照片搜尋（中繼資料版，純邏輯可單測）

struct PhotoSearchRecord: Equatable {
    let url: URL
    let fileName: String
    let folderPath: String
    let captureDate: Date?
    let importDate: Date?
    let cameraMake: String?
    let cameraModel: String?
}

enum PhotoSearch {
    /// 把 EXIF 常見的「yyyy:MM:dd HH:mm:ss」轉成日期
    static func parseEXIFDate(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let date = formatter.date(from: raw) { return date }
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: raw)
    }

    /// 可供比對的日期字串，例如 2026、2026年、12月、2026-12、2026年12月、2026-12-04
    static func dateTokens(for date: Date, calendar: Calendar = Calendar(identifier: .gregorian), timeZone: TimeZone = .current) -> [String] {
        var cal = calendar
        cal.timeZone = timeZone
        let y = cal.component(.year, from: date)
        let m = cal.component(.month, from: date)
        let d = cal.component(.day, from: date)
        let mm = String(format: "%02d", m)
        let dd = String(format: "%02d", d)
        return [
            "\(y)",
            "\(y)年",
            "\(m)月",
            "\(y)-\(mm)",
            "\(y)年\(m)月",
            "\(y)-\(mm)-\(dd)",
            "\(y)年\(m)月\(d)日"
        ]
    }

    /// 去掉空白，並把 2026/12、2026.12 正規成 2026-12
    static func canonicalDateQuery(_ raw: String) -> String {
        var q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        q = q.replacingOccurrences(of: " ", with: "")
        q = q.replacingOccurrences(of: "/", with: "-")
        q = q.replacingOccurrences(of: ".", with: "-")
        return q
    }

    static func matchesDateQuery(_ query: String, dates: [Date], calendar: Calendar = Calendar(identifier: .gregorian), timeZone: TimeZone = .current) -> Bool {
        let q = canonicalDateQuery(query)
        guard !q.isEmpty else { return false }
        for date in dates {
            let tokens = dateTokens(for: date, calendar: calendar, timeZone: timeZone)
            if tokens.contains(where: { $0.caseInsensitiveCompare(q) == .orderedSame }) {
                return true
            }
            if tokens.contains(where: { $0.hasPrefix(q + "-") }) {
                return true
            }
        }
        return false
    }

    static func textHaystacks(for record: PhotoSearchRecord) -> [String] {
        var items = [record.fileName, record.folderPath]
        items.append(contentsOf: record.folderPath.components(separatedBy: " / "))
        if let make = record.cameraMake, !make.isEmpty { items.append(make) }
        if let model = record.cameraModel, !model.isEmpty { items.append(model) }
        if let make = record.cameraMake, let model = record.cameraModel, !make.isEmpty, !model.isEmpty {
            items.append(make + " " + model)
        }
        return items
    }

    static func matches(_ record: PhotoSearchRecord, query: String, calendar: Calendar = Calendar(identifier: .gregorian), timeZone: TimeZone = .current) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return false }
        if textHaystacks(for: record).contains(where: { $0.localizedStandardContains(q) }) {
            return true
        }
        var dates: [Date] = []
        if let capture = record.captureDate { dates.append(capture) }
        if let imported = record.importDate { dates.append(imported) }
        return matchesDateQuery(q, dates: dates, calendar: calendar, timeZone: timeZone)
    }
}

// MARK: - 保險庫檔案系統層（資料夾 = 實體子目錄，無額外中繼資料檔）
//
// 向後相容說明：
// Build 1 把所有照片（UUID.jpg）直接存在 Documents/VaultPhotos/ 底下。
// 新版把 Documents/VaultPhotos/ 當作「根資料夾」，子資料夾就是其中的實體子目錄。
// 因此舊照片會原封不動出現在根目錄，不需要任何資料遷移，也沒有可能解碼失敗的 JSON／plist。

enum VaultError: LocalizedError {
    case invalidName
    case alreadyExists(String)
    case invalidDestination
    case cyclicMove

    var errorDescription: String? {
        switch self {
        case .invalidName:
            return "資料夾名稱不可為空白，也不能只包含「.」。"
        case .alreadyExists(let name):
            return "此位置已有名為「\(name)」的項目，請換一個名稱。"
        case .invalidDestination:
            return "找不到目的地資料夾。"
        case .cyclicMove:
            return "無法把資料夾移到它自己或它的子資料夾裡面。"
        }
    }
}

struct VaultFolderNode: Identifiable {
    let url: URL
    let depth: Int
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

enum VaultStore {
    // 格式定義在 VaultShared.swift（主 App 與 Share Extension 共用）
    static var photoExtensions: Set<String> { VaultFormats.photoExtensions }
    static var videoExtensions: Set<String> { VaultFormats.videoExtensions }
    /// 照片牆、搜尋、移動、刪除、統計都以這個集合為準（照片＋影片）
    static var mediaExtensions: Set<String> { VaultFormats.mediaExtensions }

    static func isMediaFile(_ url: URL) -> Bool {
        VaultFormats.isMediaFile(url)
    }

    static func isVideo(_ url: URL) -> Bool {
        VaultFormats.isVideo(url)
    }

    /// 根資料夾：Documents/VaultPhotos（與 Build 1 相同路徑）
    static var rootURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("VaultPhotos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder
    }

    // MARK: 路徑工具

    private static func components(_ url: URL) -> [String] {
        url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
    }

    static func isSamePath(_ a: URL, _ b: URL) -> Bool {
        components(a) == components(b)
    }

    /// candidate 是否等於 ancestor 或位於 ancestor 底下（用來避免資料夾循環移動）
    static func isSameOrDescendant(_ candidate: URL, of ancestor: URL) -> Bool {
        let a = components(ancestor)
        let c = components(candidate)
        return c.count >= a.count && Array(c.prefix(a.count)) == a
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// 顯示用路徑，例如「相片保險庫 / 旅遊 / 2026」
    static func displayPath(of folder: URL) -> String {
        let root = components(rootURL)
        let c = components(folder)
        guard c.count >= root.count, Array(c.prefix(root.count)) == root else {
            return folder.lastPathComponent
        }
        return ([appDisplayName] + c.dropFirst(root.count)).joined(separator: " / ")
    }

    // MARK: 列表

    static func list(in directory: URL) -> (folders: [URL], photos: [URL]) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], [])
        }

        var folders: [URL] = []
        var photos: [(url: URL, date: Date)] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .isDirectoryKey])
            if values?.isDirectory == true {
                folders.append(url)
            } else if isMediaFile(url) {
                photos.append((url, values?.creationDate ?? .distantPast))
            }
        }
        folders.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        photos.sort { $0.date > $1.date }
        return (folders, photos.map { $0.url })
    }

    /// 遞迴列出 directory 底下所有資料夾（含縮排深度），用於「移動到…」選單
    static func folderTree(under directory: URL, depth: Int = 1) -> [VaultFolderNode] {
        var result: [VaultFolderNode] = []
        for folder in list(in: directory).folders {
            result.append(VaultFolderNode(url: folder, depth: depth))
            result.append(contentsOf: folderTree(under: folder, depth: depth + 1))
        }
        return result
    }

    /// 遞迴統計資料夾內容（照片數、子資料夾數）
    static func countContents(of folder: URL) -> (photos: Int, folders: Int) {
        let entries = list(in: folder)
        var photos = entries.photos.count
        var folders = entries.folders.count
        for sub in entries.folders {
            let inner = countContents(of: sub)
            photos += inner.photos
            folders += inner.folders
        }
        return (photos, folders)
    }

    // MARK: 名稱處理

    static func sanitizedFolderName(_ raw: String) throws -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        name = name.replacingOccurrences(of: "/", with: "-")
        name = name.replacingOccurrences(of: ":", with: "-")
        name = name.replacingOccurrences(of: "\0", with: "")
        if name.count > 100 { name = String(name.prefix(100)) }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // 以「.」開頭會被視為隱藏項目而在列表中消失，因此一律不允許
        if name.isEmpty || name.hasPrefix(".") { throw VaultError.invalidName }
        return name
    }

    /// 目的地已有同名項目時，自動加上「 2」「 3」…
    static func uniqueURL(for fileName: String, in directory: URL) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent(fileName)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }
        let ext = (fileName as NSString).pathExtension
        let base = (fileName as NSString).deletingPathExtension
        var index = 2
        repeat {
            let newName = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            candidate = directory.appendingPathComponent(newName)
            index += 1
        } while fm.fileExists(atPath: candidate.path)
        return candidate
    }

    // MARK: 資料夾操作

    @discardableResult
    static func createFolder(named rawName: String, in parent: URL) throws -> URL {
        let name = try sanitizedFolderName(rawName)
        let target = parent.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: target.path) {
            throw VaultError.alreadyExists(name)
        }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return target
    }

    @discardableResult
    static func renameFolder(_ folder: URL, to rawName: String) throws -> URL {
        let name = try sanitizedFolderName(rawName)
        let target = folder.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        let onlyCaseChanged = name.compare(folder.lastPathComponent, options: .caseInsensitive) == .orderedSame
        if name == folder.lastPathComponent { return folder }
        if !onlyCaseChanged && FileManager.default.fileExists(atPath: target.path) {
            throw VaultError.alreadyExists(name)
        }
        try FileManager.default.moveItem(at: folder, to: target)
        return target
    }

    /// 把照片或資料夾移到 destination 資料夾。資料夾不可移入自己或自己的子孫。
    @discardableResult
    static func move(_ item: URL, into destination: URL) throws -> URL {
        guard isDirectory(destination) else { throw VaultError.invalidDestination }
        if isDirectory(item), isSameOrDescendant(destination, of: item) {
            throw VaultError.cyclicMove
        }
        if isSamePath(item.deletingLastPathComponent(), destination) { return item }
        let target = uniqueURL(for: item.lastPathComponent, in: destination)
        try FileManager.default.moveItem(at: item, to: target)
        return target
    }

    /// 刪除資料夾與其下所有照片、子資料夾
    static func deleteFolderWithContents(_ folder: URL) throws {
        evictThumbnails(for: [folder])
        try FileManager.default.removeItem(at: folder)
    }

    /// 批次刪除照片與資料夾（資料夾連同其下所有內容一起刪除）。已不存在的項目會略過。
    /// 刪除前會先收集路徑並清掉對應縮圖快取。
    static func deleteItems(_ items: [URL]) throws {
        evictThumbnails(for: items)
        var firstError: Error?
        for item in items {
            guard FileManager.default.fileExists(atPath: item.path) else { continue }
            do {
                try FileManager.default.removeItem(at: item)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError = firstError { throw firstError }
    }

    /// 只刪除資料夾本身，裡面的照片與子資料夾移到上一層（同名自動改名，不會覆蓋）
    static func dissolveFolder(_ folder: URL) throws {
        evictThumbnails(for: [folder]) // 內容會換路徑，先清舊路徑的縮圖
        let parent = folder.deletingLastPathComponent()
        let fm = FileManager.default
        let children = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])
        for child in children {
            let target = uniqueURL(for: child.lastPathComponent, in: parent)
            try fm.moveItem(at: child, to: target)
        }
        try fm.removeItem(at: folder)
    }

    // MARK: 縮圖快取（鍵值為檔案路徑；不依賴 UIKit，方便測試）

    /// 遞迴收集 items 底下所有照片與影片路徑（資料夾會往下走）
    static func photoURLs(under items: [URL]) -> [URL] {
        var result: [URL] = []
        for item in items {
            if isDirectory(item) {
                let entries = list(in: item)
                result.append(contentsOf: photoURLs(under: entries.photos + entries.folders))
            } else if isMediaFile(item) {
                result.append(item)
            }
        }
        return result
    }

    static func evictThumbnail(for url: URL) {
        evictSearchMeta(for: url)
        evictVideoDuration(for: url)
        #if canImport(UIKit)
        thumbnailCache.removeObject(forKey: url.path as NSString) // 相容舊的未分尺寸鍵
        for size in thumbnailPixelSizes {
            thumbnailCache.removeObject(forKey: thumbnailCacheKey(url, maxPixel: size))
        }
        #endif
    }

    static func evictThumbnails(for items: [URL]) {
        for url in photoURLs(under: items) {
            evictThumbnail(for: url)
        }
    }

    // MARK: 搜尋中繼資料快取

    private struct SearchMetaCacheEntry {
        var fileSize: Int
        var modificationDate: Date
        var captureDate: Date?
        var cameraMake: String?
        var cameraModel: String?
    }

    private static var searchMetaCache: [String: SearchMetaCacheEntry] = [:]
    private static let searchMetaLock = NSLock()

    static func evictSearchMeta(for url: URL) {
        searchMetaLock.lock()
        searchMetaCache.removeValue(forKey: url.path)
        searchMetaLock.unlock()
    }

    static func readEXIF(from url: URL) -> (date: Date?, make: String?, model: String?) {
        if isVideo(url) { return readVideoMetadata(from: url) }
        #if canImport(ImageIO)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (nil, nil, nil)
        }
        var date: Date?
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let raw = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
            if let raw = raw {
                date = PhotoSearch.parseEXIFDate(raw)
            }
        }
        var make: String?
        var model: String?
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            if date == nil, let raw = tiff[kCGImagePropertyTIFFDateTime] as? String {
                date = PhotoSearch.parseEXIFDate(raw)
            }
            make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (date, make, model)
        #else
        return (nil, nil, nil)
        #endif
    }

    /// 影片的拍攝日期與相機型號（QuickTime／通用中繼資料）。讀不到就回傳 nil，搜尋仍可用檔名、資料夾、匯入日期。
    static func readVideoMetadata(from url: URL) -> (date: Date?, make: String?, model: String?) {
        let asset = AVURLAsset(url: url)
        let items = asset.commonMetadata + asset.metadata(forFormat: .quickTimeMetadata)
        var date: Date?
        var make: String?
        var model: String?
        for item in items {
            let key = item.identifier?.rawValue ?? ""
            if date == nil, item.commonKey == .commonKeyCreationDate || key == AVMetadataIdentifier.quickTimeMetadataCreationDate.rawValue {
                if let d = item.dateValue {
                    date = d
                } else if let raw = item.stringValue {
                    date = ISO8601DateFormatter().date(from: raw) ?? PhotoSearch.parseEXIFDate(raw)
                }
            }
            if make == nil, item.commonKey == .commonKeyMake || key == AVMetadataIdentifier.quickTimeMetadataMake.rawValue {
                make = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if model == nil, item.commonKey == .commonKeyModel || key == AVMetadataIdentifier.quickTimeMetadataModel.rawValue {
                model = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return (date, make, model)
    }

    static func searchRecord(for url: URL) -> PhotoSearchRecord {
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey])
        let importDate = values?.creationDate ?? values?.contentModificationDate
        let size = values?.fileSize ?? -1
        let mtime = values?.contentModificationDate ?? importDate ?? .distantPast

        var capture: Date?
        var make: String?
        var model: String?
        var usedCache = false
        searchMetaLock.lock()
        if let cached = searchMetaCache[url.path], cached.fileSize == size, cached.modificationDate == mtime {
            capture = cached.captureDate
            make = cached.cameraMake
            model = cached.cameraModel
            usedCache = true
        }
        searchMetaLock.unlock()

        if !usedCache {
            let exif = readEXIF(from: url)
            capture = exif.date
            make = exif.make
            model = exif.model
            searchMetaLock.lock()
            searchMetaCache[url.path] = SearchMetaCacheEntry(
                fileSize: size,
                modificationDate: mtime,
                captureDate: capture,
                cameraMake: make,
                cameraModel: model
            )
            searchMetaLock.unlock()
        }

        return PhotoSearchRecord(
            url: url,
            fileName: url.lastPathComponent,
            folderPath: displayPath(of: url.deletingLastPathComponent()),
            captureDate: capture,
            importDate: importDate,
            cameraMake: make,
            cameraModel: model
        )
    }

    static func searchPhotos(query: String) -> [PhotoSearchRecord] {
        let entries = list(in: rootURL)
        let photos = photoURLs(under: entries.photos + entries.folders)
        return photos
            .map { searchRecord(for: $0) }
            .filter { PhotoSearch.matches($0, query: query) }
            .sorted { lhs, rhs in
                let left = lhs.captureDate ?? lhs.importDate ?? .distantPast
                let right = rhs.captureDate ?? rhs.importDate ?? .distantPast
                return left > right
            }
    }

    // MARK: 匯入與縮圖

    /// 1.1：把相簿給的原始影像位元組「原封不動」存進保險庫，不再重新壓縮，EXIF／拍攝資訊完整保留。
    /// 用 ImageIO 讀出實際格式（HEIC／HEIF／JPEG／PNG）決定副檔名；檔名仍是 UUID，與 1.0 相同。
    /// 其他少見格式（GIF、TIFF、RAW 等）照片牆無法列出，才退回轉成 JPEG（保留中繼資料）。
    static func saveOriginalImage(from rawData: Data, into directory: URL) -> Result<URL, VaultImportError> {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(rawData as CFData, nil),
                  CGImageSourceGetCount(source) > 0 else {
                return .failure(.unreadable)
            }
            return VaultFormats.storeOriginalImageResult(source: source, originalData: rawData, originalFile: nil, into: directory)
        }
    }

    static func videoExtension(for fileURL: URL) -> String {
        VaultFormats.videoExtension(for: fileURL)
    }

    /// 把匯入時暫存的影片檔「移動」進保險庫（同一個 App 容器內是改名，不會再複製一次，也不會整包讀進記憶體）
    static func storeImportedVideo(at tempURL: URL, into directory: URL) -> Result<URL, VaultImportError> {
        if let dirError = VaultFormats.ensureDirectory(directory) {
            try? FileManager.default.removeItem(at: tempURL)
            return .failure(dirError)
        }
        let fileURL = directory.appendingPathComponent("\(UUID().uuidString).\(videoExtension(for: tempURL))")
        do {
            try FileManager.default.moveItem(at: tempURL, to: fileURL)
            return .success(fileURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            return .failure(VaultImportError.fromWrite(error))
        }
    }

    // MARK: 影片長度（快取）

    private static var videoDurationCache: [String: Double] = [:]
    private static let videoDurationLock = NSLock()

    static func evictVideoDuration(for url: URL) {
        videoDurationLock.lock()
        videoDurationCache.removeValue(forKey: url.path)
        videoDurationLock.unlock()
    }

    /// 影片長度（秒）。在背景執行緒呼叫。
    static func videoDuration(for url: URL) -> Double? {
        guard isVideo(url) else { return nil }
        videoDurationLock.lock()
        let cached = videoDurationCache[url.path]
        videoDurationLock.unlock()
        if let cached = cached { return cached }
        let seconds = AVURLAsset(url: url).duration.seconds
        guard seconds.isFinite, seconds >= 0 else { return nil }
        videoDurationLock.lock()
        videoDurationCache[url.path] = seconds
        videoDurationLock.unlock()
        return seconds
    }

    private static let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 800
        return cache
    }()

    static let thumbnailPixelSizes: [CGFloat] = [120, 160, 240, 320, 400]

    static func thumbnailCacheKey(_ url: URL, maxPixel: CGFloat) -> NSString {
        "\(url.path)#\(Int(maxPixel))" as NSString
    }

    /// 以 ImageIO 直接解出縮圖，避免格狀列表把每張原圖整張載入記憶體
    static func thumbnail(for url: URL, maxPixel: CGFloat = 320) -> UIImage? {
        let key = thumbnailCacheKey(url, maxPixel: maxPixel)
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        if isVideo(url) {
            guard let image = videoThumbnail(for: url, maxPixel: maxPixel) else { return nil }
            thumbnailCache.setObject(image, forKey: key)
            return image
        }
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cgImage)
        thumbnailCache.setObject(image, forKey: key)
        return image
    }

    /// 影片縮圖：AVAssetImageGenerator 取開頭附近一格，套用影片方向
    static func videoThumbnail(for url: URL, maxPixel: CGFloat) -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        let duration = asset.duration.seconds
        let seconds = (duration.isFinite && duration > 0) ? min(1.0, duration / 2) : 0
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// 全螢幕用的照片：以 ImageIO 解碼（支援 HEIC／PNG／JPEG，套用 EXIF 方向），最長邊限制避免大圖吃光記憶體
    static func fullImage(for url: URL, maxPixel: CGFloat = ZoomResolution.basePixel) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// 原圖像素尺寸（只讀檔頭，不解碼）
    static func pixelSize(for url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = props[kCGImagePropertyPixelHeight] as? NSNumber else {
            return nil
        }
        return CGSize(width: width.doubleValue, height: height.doubleValue)
    }

    /// 長度顯示，例如 0:42、12:05、1:02:03
    static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - 影片匯入（以檔案方式接收，不整包讀進記憶體）

struct VaultVideoFile: Transferable {
    /// 已複製到 App 暫存區的影片檔，之後由 VaultStore.storeImportedVideo 移進保險庫
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            // received.file 只在這個區塊內有效，必須先複製出來
            let ext = VaultStore.videoExtension(for: received.file)
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("vault-import-\(UUID().uuidString)")
                .appendingPathExtension(ext)
            try FileManager.default.copyItem(at: received.file, to: temp)
            return VaultVideoFile(url: temp)
        }
    }
}

// MARK: - 根畫面

extension Notification.Name {
    /// 保險庫內容在畫面之外被改變（例如從「分享」收件匣搬入），各資料夾畫面重新整理
    static let vaultContentsDidChange = Notification.Name("vaultContentsDidChange")
}

struct ContentView: View {
    @State private var searchText = ""
    @State private var shareInboxMessage: String?
    @State private var isDrainingInbox = false
    @State private var didAutoShowPaywall = false
    @ObservedObject private var purchases = PurchaseManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            VaultFolderView(folderURL: VaultStore.rootURL, isRoot: true, searchText: $searchText)
        }
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜尋檔名、資料夾或日期"
        )
        .onAppear { refreshEntitlementAndInbox() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshEntitlementAndInbox() }
        }
        .sheet(isPresented: $purchases.isPaywallPresented) {
            PaywallView(pendingShareCount: purchases.pendingShareCount)
        }
        .onChange(of: purchases.entitlement) { newValue in
            // 剛買斷或開始試用：把等待中的分享項目存進來
            if newValue.canAddItems { importShareInbox() }
        }
        .alert("已從分享存入", isPresented: shareInboxBinding) {
            Button("好", role: .cancel) {}
        } message: {
            Text(shareInboxMessage ?? "")
        }
    }

    private var shareInboxBinding: Binding<Bool> {
        Binding(get: { shareInboxMessage != nil }, set: { if !$0 { shareInboxMessage = nil } })
    }

    /// 每次啟動／回前景：更新購買狀態，再決定要不要搬入分享收件匣或顯示試用畫面
    private func refreshEntitlementAndInbox() {
        Task { @MainActor in
            if purchases.products.isEmpty { await purchases.loadProducts() }
            await purchases.refresh()
            if purchases.entitlement.canAddItems {
                importShareInbox()
            } else {
                let pending = await Task.detached(priority: .utility) { ShareInbox.pendingCount() }.value
                purchases.pendingShareCount = pending
                NotificationCenter.default.post(name: .vaultContentsDidChange, object: nil)
                // 新使用者或試用到期：每次開啟 App 自動顯示一次試用／買斷畫面（可關閉，照片仍可瀏覽）
                if !didAutoShowPaywall || pending > 0 {
                    didAutoShowPaywall = true
                    purchases.isPaywallPresented = true
                }
            }
        }
    }

    /// 把 Share Extension 存進 App Group 收件匣的照片／影片搬到保險庫根目錄（需在可新增狀態）
    private func importShareInbox() {
        guard purchases.entitlement.canAddItems else { return }
        // 啟動時 onAppear 與 scenePhase 可能同時觸發，只跑一次
        guard !isDrainingInbox else { return }
        isDrainingInbox = true
        Task { @MainActor in
            let root = VaultStore.rootURL
            let moved = await Task.detached(priority: .utility) {
                ShareInbox.drain(into: root)
            }.value
            isDrainingInbox = false
            // 每次回到前景都重新掃描目前畫面（檔案也可能由其他方式改變），有搬入時另外提示
            NotificationCenter.default.post(name: .vaultContentsDidChange, object: nil)
            purchases.pendingShareCount = 0
            guard moved > 0 else { return }
            shareInboxMessage = "從「照片」分享的 \(moved) 個項目已存入「\(appDisplayName)」最上層。"
        }
    }
}

// MARK: - 資料夾畫面（根目錄與所有子資料夾共用，可無限層遞迴）

struct VaultFolderView: View {
    let folderURL: URL
    let isRoot: Bool
    @Binding var searchText: String

    @State private var folders: [URL] = []
    @State private var photos: [URL] = []

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var importProgress = 0
    @State private var importTotal = 0

    @State private var fullScreenPhoto: MediaPagerRef?

    @State private var isSelecting = false
    @State private var selection: Set<URL> = []

    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renameTarget: URL?
    @State private var renameText = ""
    @State private var deleteTarget: URL?
    @State private var showMoveSheet = false
    @State private var moveItems: [URL] = []
    /// 目前拖拉經過的資料夾（醒目提示用）
    @State private var dropTargetFolder: URL?
    @State private var showBatchDelete = false
    @State private var photoToDelete: URL?
    @State private var message: String?
    @ObservedObject private var purchases = PurchaseManager.shared

    /// 與系統「照片」類似，所有資料夾共用同一密度，關掉 App 後也會記住
    @AppStorage("vaultGridColumns") private var storedColumns = GridDensity.defaultColumns
    @State private var isPinching = false
    @State private var pinchStartColumns = GridDensity.defaultColumns

    @State private var searchResults: [PhotoSearchRecord] = []
    @State private var isSearchRunning = false
    @State private var searchTask: Task<Void, Never>?

    private var resolvedColumns: Int { GridDensity.nearest(storedColumns) }

    private var gridSpacing: CGFloat { GridDensity.spacing(for: resolvedColumns) }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: gridSpacing), count: resolvedColumns)
    }

    private var thumbnailMaxPixel: CGFloat { GridDensity.thumbnailMaxPixel(for: resolvedColumns) }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if !isPinching {
                    pinchStartColumns = resolvedColumns
                    isPinching = true
                }
                let next = GridDensity.columnCount(from: pinchStartColumns, magnification: value)
                if next != storedColumns {
                    storedColumns = next
                }
            }
            .onEnded { value in
                let next = GridDensity.columnCount(from: pinchStartColumns, magnification: value)
                withAnimation(.easeInOut(duration: 0.22)) {
                    storedColumns = next
                }
                isPinching = false
            }
    }

    private var title: String {
        if isSearchActive {
            if isSearchRunning && searchResults.isEmpty {
                return "搜尋中…"
            }
            return "\(searchResults.count) 項結果"
        }
        if isSelecting {
            return "已選 \(selection.count) 項"
        }
        return isRoot ? appDisplayName : folderURL.lastPathComponent
    }

    private var activeSearchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearchActive: Bool { !activeSearchQuery.isEmpty }

    private var allItems: [URL] { folders + photos }

    private var isAllSelected: Bool {
        !allItems.isEmpty && allItems.allSatisfy { selection.contains($0) }
    }

    var body: some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(isSelecting || !isRoot ? .inline : .large)
            .navigationBarBackButtonHidden(isSelecting)
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .bottom) {
                if isSelecting { selectionActionBar }
            }
            .onChange(of: selectedItems) { newItems in
                guard !newItems.isEmpty else { return }
                Task {
                    await importPhotos(newItems)
                }
            }
            .fullScreenCover(item: $fullScreenPhoto) { photo in
                FullScreenMediaPager(
                    items: photo.items,
                    startURL: photo.startURL,
                    onDismiss: { fullScreenPhoto = nil },
                    onDelete: { url in deleteFromViewer(url) } // 成功才從全螢幕清單移除並切到下一張
                )
            }
            .sheet(isPresented: $showMoveSheet) {
                MoveDestinationView(items: moveItems) { destination in
                    performMove(moveItems, to: destination)
                }
            }
            .alert("新增資料夾", isPresented: $showNewFolder) {
                TextField("資料夾名稱", text: $newFolderName)
                Button("建立") { createFolder() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("將建立在「\(VaultStore.displayPath(of: folderURL))」裡面")
            }
            .alert("重新命名資料夾", isPresented: renameBinding) {
                TextField("資料夾名稱", text: $renameText)
                Button("儲存") { renameFolder() }
                Button("取消", role: .cancel) { renameTarget = nil }
            }
            .confirmationDialog(
                deleteDialogTitle,
                isPresented: deleteBinding,
                titleVisibility: .visible
            ) {
                Button("刪除資料夾與其中所有內容", role: .destructive) { deleteSelectedFolder(keepContents: false) }
                Button("只刪除資料夾，內容移到上一層") { deleteSelectedFolder(keepContents: true) }
                Button("取消", role: .cancel) { deleteTarget = nil }
            } message: {
                Text(deleteDialogMessage)
            }
            .alert("提示", isPresented: messageBinding) {
                Button("好", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .alert("刪除已選項目？", isPresented: $showBatchDelete) {
                Button("刪除", role: .destructive) { deleteSelection() }
                Button("取消", role: .cancel) {}
            } message: {
                Text(batchDeleteMessage)
            }
            .alert(photoDeleteTitle, isPresented: photoDeleteBinding) {
                Button("刪除", role: .destructive) { deletePhoto(photoToDelete) }
                Button("取消", role: .cancel) { photoToDelete = nil }
            } message: {
                Text("刪除後無法復原。")
            }
            .onChange(of: searchText) { _ in
                scheduleSearch()
            }
            .onAppear {
                reload()
                if isSearchActive { scheduleSearch() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .vaultContentsDidChange)) { _ in
                reload()
            }
    }

    // MARK: 畫面內容

    @ViewBuilder
    private var content: some View {
        if isSearchActive {
            searchResultsContent
        } else if folders.isEmpty && photos.isEmpty {
            emptyState
        } else {
            ScrollView {
                if isImporting {
                    importProgressText
                }
                LazyVGrid(columns: gridColumns, spacing: gridSpacing) {
                    ForEach(folders, id: \.self) { folder in
                        folderCell(folder)
                    }
                    ForEach(photos, id: \.self) { photo in
                        photoCell(photo)
                    }
                }
                .padding(gridSpacing)
                .animation(.easeInOut(duration: 0.22), value: resolvedColumns)
            }
            .simultaneousGesture(pinchGesture)
        }
    }

    @ViewBuilder
    private var searchResultsContent: some View {
        if isSearchRunning && searchResults.isEmpty {
            centeredScrollableState {
                ProgressView()
                Text("正在搜尋保險庫…")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        } else if searchResults.isEmpty {
            centeredScrollableState {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 40))
                    .foregroundColor(.secondary)
                Text("找不到符合「\(activeSearchQuery)」的照片或影片")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("目前可搜檔名、資料夾名稱、拍攝或匯入日期（例如 2026、12月、2026-12），以及相機型號。尚不支援依照片內容搜尋，因此「鬆餅」只有檔名或資料夾名稱含這幾個字時才找得到。")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        } else {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: gridSpacing) {
                    ForEach(searchResults, id: \.url) { record in
                        searchPhotoCell(record)
                    }
                }
                .padding(gridSpacing)
                .animation(.easeInOut(duration: 0.22), value: resolvedColumns)
            }
            .simultaneousGesture(pinchGesture)
        }
    }

    @ViewBuilder
    private func searchPhotoCell(_ record: PhotoSearchRecord) -> some View {
        Button {
            fullScreenPhoto = MediaPagerRef(items: searchResults.map { $0.url }, startURL: record.url)
        } label: {
            ThumbnailView(url: record.url, maxPixel: thumbnailMaxPixel)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                photoToDelete = record.url
            } label: {
                Label("刪除", systemImage: "trash")
            }
        }
    }

    /// 空狀態與搜尋無結果：置中顯示，內容比畫面高時（iPhone SE、大字體）可以捲動
    private func centeredScrollableState<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        // 先在 GeometryReader 外面建好內容：content 不是 @escaping，不能在 GeometryReader 的 closure 裡呼叫
        let built = content()
        return GeometryReader { geo in
            ScrollView {
                VStack(spacing: 12) {
                    built
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 24)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
        }
    }

    private var importProgressText: some View {
        Text("匯入中 \(importProgress) / \(importTotal)…")
            .font(.footnote)
            .foregroundColor(.secondary)
            .padding(.top, 8)
            .accessibilityLabel("匯入中，第 \(importProgress) 個，共 \(importTotal) 個")
    }

    private var emptyState: some View {
        // 空資料夾匯入時也顯示進度（以前只畫在有內容的列表裡，第一次匯入看不到）
        centeredScrollableState {
            if isImporting {
                importProgressText
            }
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text(isRoot ? "尚未儲存任何照片或影片" : "這個資料夾是空的")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("點擊右上角「＋」從相簿複製照片或影片到保險庫（保留原始檔，可一次選取任意數量）。要用「選取」一次移動或刪除多個項目，資料夾請從「⋯」選單新增。也可以長按照片拖到資料夾上放開，直接移進資料夾。相簿原檔刪除也不受影響。")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
    }

    @ViewBuilder
    private func folderCell(_ folder: URL) -> some View {
        if isSelecting {
            Button {
                toggleSelection(folder)
            } label: {
                FolderTile(name: folder.lastPathComponent, columns: resolvedColumns)
                    .overlay(alignment: .topTrailing) { SelectionBadge(isSelected: selection.contains(folder), columns: resolvedColumns) }
                    .modifier(DropTargetHighlight(isTargeted: dropTargetFolder == folder, columns: resolvedColumns))
            }
            .buttonStyle(.plain)
            .onDrag { VaultDrag.itemProvider(for: dragItems(for: folder)) }
            .onDrop(of: [VaultDrag.typeIdentifier], isTargeted: dropTargetBinding(for: folder)) { providers in
                handleDrop(providers, onto: folder)
            }
        } else {
            NavigationLink {
                VaultFolderView(folderURL: folder, isRoot: false, searchText: $searchText)
            } label: {
                FolderTile(name: folder.lastPathComponent, columns: resolvedColumns)
                    .modifier(DropTargetHighlight(isTargeted: dropTargetFolder == folder, columns: resolvedColumns))
            }
            .buttonStyle(.plain)
            .onDrag { VaultDrag.itemProvider(for: dragItems(for: folder)) }
            .contextMenu {
                Button {
                    renameText = folder.lastPathComponent
                    renameTarget = folder
                } label: {
                    Label("重新命名", systemImage: "pencil")
                }
                Button {
                    moveItems = [folder]
                    showMoveSheet = true
                } label: {
                    Label("移動到…", systemImage: "folder")
                }
                Button(role: .destructive) {
                    deleteTarget = folder
                } label: {
                    Label("刪除", systemImage: "trash")
                }
            }
            .onDrop(of: [VaultDrag.typeIdentifier], isTargeted: dropTargetBinding(for: folder)) { providers in
                handleDrop(providers, onto: folder)
            }
        }
    }

    // MARK: 拖拉到資料夾

    /// 選取模式下拖的是已選項目 → 一起拖全部已選項目（依畫面順序）；否則只拖這一個
    private func dragItems(for url: URL) -> [URL] {
        if isSelecting && selection.contains(url) {
            return allItems.filter { selection.contains($0) }
        }
        return [url]
    }

    private func dropTargetBinding(for folder: URL) -> Binding<Bool> {
        Binding(
            get: { dropTargetFolder == folder },
            set: { targeted in
                if targeted {
                    dropTargetFolder = folder
                } else if dropTargetFolder == folder {
                    dropTargetFolder = nil
                }
            }
        )
    }

    private func handleDrop(_ providers: [NSItemProvider], onto folder: URL) -> Bool {
        VaultDrag.loadItems(from: providers) { items in
            dropTargetFolder = nil
            let movable = VaultDrag.movableItems(items, into: folder)
            // 放回原資料夾或放到自己身上：什麼都不做
            guard !movable.isEmpty else { return }
            let failed = performMove(movable, to: folder)
            if failed < movable.count {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    @ViewBuilder
    private func photoCell(_ photo: URL) -> some View {
        Button {
            if isSelecting {
                toggleSelection(photo)
            } else {
                fullScreenPhoto = MediaPagerRef(items: photos, startURL: photo)
            }
        } label: {
            ThumbnailView(url: photo, maxPixel: thumbnailMaxPixel)
                .overlay(alignment: .topTrailing) {
                    if isSelecting {
                        SelectionBadge(isSelected: selection.contains(photo), columns: resolvedColumns)
                    }
                }
        }
        .buttonStyle(.plain)
        // 長按拖到資料夾上放開＝移進資料夾；選取模式下拖已選的項目會一起帶走全部已選項目
        .onDrag { VaultDrag.itemProvider(for: dragItems(for: photo)) }
        .contextMenu {
            if !isSelecting {
                Button {
                    moveItems = [photo]
                    showMoveSheet = true
                } label: {
                    Label("移動到…", systemImage: "folder")
                }
                Button(role: .destructive) {
                    photoToDelete = photo
                } label: {
                    Label("刪除", systemImage: "trash")
                }
            }
        }
    }

    // MARK: 工具列

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if isSelecting {
                Button(isAllSelected ? "取消全選" : "全選") { toggleSelectAll() }
                    .disabled(allItems.isEmpty)
                Button("完成") { exitSelection() }
            } else {
                Button("選取") { enterSelection() }
                    .disabled(allItems.isEmpty || isImporting || isSearchActive)
                if purchases.entitlement.canAddItems {
                    importPicker
                } else {
                    // 試用到期或尚未開始試用：按「＋」改成顯示試用／買斷畫面
                    Button {
                        purchases.isPaywallPresented = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("匯入照片或影片（需要解鎖）")
                }
                Menu {
                    Button {
                        newFolderName = ""
                        showNewFolder = true
                    } label: {
                        Label("新增資料夾", systemImage: "folder.badge.plus")
                    }
                    Button {
                        purchases.isPaywallPresented = true
                    } label: {
                        Label(purchaseMenuTitle, systemImage: "lock.open")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    private var purchaseMenuTitle: String {
        switch purchases.entitlement {
        case .trial(let expires):
            return "試用剩 \(EntitlementPolicy.daysRemaining(until: expires, now: Date())) 天・買斷／恢復購買"
        case .grandfathered, .unlocked:
            return "已解鎖完整版"
        default:
            return "免費試用／買斷／恢復購買"
        }
    }

    private var importPicker: some View {
                PhotosPicker(
                    selection: $selectedItems,
                    maxSelectionCount: nil, // nil = 不限張數（Build 1 為 10 張）
                    matching: .any(of: [.images, .videos]),
                    // .current：不要轉檔，拿到相簿裡的原始格式（HEIC 維持 HEIC、HEVC 影片維持原檔）
                    preferredItemEncoding: .current
                ) {
                    if isImporting {
                        ProgressView()
                    } else {
                        Image(systemName: "plus")
                    }
                }
                .disabled(isImporting)
                .accessibilityLabel("匯入照片或影片")
    }

    /// 用 safeAreaInset 自訂底部工具列，避免 iOS 16 NavigationStack 的 .toolbar(..., for: .bottomBar) 有時不會出現
    private var selectionActionBar: some View {
        HStack(spacing: 16) {
            Button {
                moveItems = Array(selection)
                showMoveSheet = true
            } label: {
                Label("移動到…", systemImage: "folder")
            }
            .disabled(selection.isEmpty)

            Spacer()

            selectionShareButton
                .disabled(selectedShareURLs.isEmpty)

            Spacer()

            Button(role: .destructive) {
                showBatchDelete = true
            } label: {
                Label("刪除", systemImage: "trash")
            }
            .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    /// 要分享的檔案：照片牆順序的已選照片／影片，加上已選資料夾裡（含子資料夾）的所有照片／影片
    private var selectedShareURLs: [URL] {
        let direct = photos.filter { selection.contains($0) }
        let nested = VaultStore.photoURLs(under: folders.filter { selection.contains($0) })
        return direct + nested
    }

    @ViewBuilder
    private var selectionShareButton: some View {
        let urls = selectedShareURLs
        if urls.contains(where: { VaultFormats.isHEIF($0) }) {
            Menu {
                Button {
                    VaultShare.share(urls, convertHEIFToJPEG: false)
                } label: {
                    Label("分享原始檔", systemImage: "square.and.arrow.up")
                }
                Button {
                    VaultShare.share(urls, convertHEIFToJPEG: true)
                } label: {
                    Label("HEIC 轉成 JPEG 再分享", systemImage: "photo")
                }
            } label: {
                Label("分享", systemImage: "square.and.arrow.up")
            }
        } else {
            Button {
                VaultShare.share(urls, convertHEIFToJPEG: false)
            } label: {
                Label("分享", systemImage: "square.and.arrow.up")
            }
        }
    }

    // MARK: Binding 輔助

    private var renameBinding: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })
    }

    private var messageBinding: Binding<Bool> {
        Binding(get: { message != nil }, set: { if !$0 { message = nil } })
    }

    private var photoDeleteBinding: Binding<Bool> {
        Binding(get: { photoToDelete != nil }, set: { if !$0 { photoToDelete = nil } })
    }

    private var photoDeleteTitle: String {
        if let url = photoToDelete, VaultStore.isVideo(url) { return "刪除這部影片？" }
        return "刪除這張照片？"
    }

    private var deleteDialogTitle: String {
        "刪除資料夾「\(deleteTarget?.lastPathComponent ?? "")」？"
    }

    private var deleteDialogMessage: String {
        guard let target = deleteTarget else { return "" }
        let counts = VaultStore.countContents(of: target)
        if counts.photos == 0 && counts.folders == 0 { return "這個資料夾是空的。" }
        return "裡面共有 \(counts.photos) 個照片／影片、\(counts.folders) 個子資料夾。刪除內容後無法復原。"
    }

    private var batchDeleteMessage: String {
        let selectedPhotos = photos.filter { selection.contains($0) }
        let selectedFolders = folders.filter { selection.contains($0) }
        var nestedPhotos = 0
        var nestedFolders = 0
        for folder in selectedFolders {
            let counts = VaultStore.countContents(of: folder)
            nestedPhotos += counts.photos
            nestedFolders += counts.folders
        }

        var parts: [String] = []
        if !selectedPhotos.isEmpty {
            parts.append("\(selectedPhotos.count) 個照片／影片")
        }
        if !selectedFolders.isEmpty {
            var folderPart = "\(selectedFolders.count) 個資料夾"
            if nestedPhotos > 0 || nestedFolders > 0 {
                folderPart += "（內含 \(nestedPhotos) 個照片／影片、\(nestedFolders) 個子資料夾）"
            }
            parts.append(folderPart)
        }
        let summary = parts.isEmpty ? "已選項目" : parts.joined(separator: "與")
        return "即將刪除 \(summary)。刪除後無法復原。"
    }

    // MARK: 動作

    private func reload() {
        let entries = VaultStore.list(in: folderURL)
        folders = entries.folders
        photos = entries.photos
        selection = selection.intersection(Set(entries.folders + entries.photos))
        if isSearchActive { scheduleSearch() }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let query = activeSearchQuery
        guard !query.isEmpty else {
            searchResults = []
            isSearchRunning = false
            return
        }
        isSearchRunning = true
        searchTask = Task {
            let found = await Task.detached(priority: .utility) {
                VaultStore.searchPhotos(query: query)
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                searchResults = found
                isSearchRunning = false
            }
        }
    }

    private func toggleSelection(_ url: URL) {
        if selection.contains(url) {
            selection.remove(url)
        } else {
            selection.insert(url)
        }
    }

    private func enterSelection() {
        selection = []
        isSelecting = true
    }

    private func toggleSelectAll() {
        if isAllSelected {
            selection = []
        } else {
            selection = Set(allItems)
        }
    }

    private func exitSelection() {
        isSelecting = false
        selection = []
    }

    private func deleteSelection() {
        let items = Array(selection)
        do {
            try VaultStore.deleteItems(items)
        } catch {
            message = error.localizedDescription
        }
        exitSelection()
        reload()
    }

    /// 全螢幕刪除：回傳是否真的刪掉。失敗時全螢幕保持原狀並自己顯示錯誤（照片牆的提示框被全螢幕蓋住看不到）
    private func deleteFromViewer(_ url: URL) -> Bool {
        do {
            try VaultStore.deleteItems([url])
        } catch {
            reload()
            return false
        }
        reload()
        return !FileManager.default.fileExists(atPath: url.path)
    }

    private func deletePhoto(_ url: URL?, dismissFullScreen: Bool = false) {
        photoToDelete = nil
        if dismissFullScreen {
            fullScreenPhoto = nil
        }
        guard let url = url else { return }
        do {
            try VaultStore.deleteItems([url])
        } catch {
            message = error.localizedDescription
        }
        reload()
    }

    private func createFolder() {
        do {
            try VaultStore.createFolder(named: newFolderName, in: folderURL)
        } catch {
            message = error.localizedDescription
        }
        newFolderName = ""
        reload()
    }

    private func renameFolder() {
        guard let target = renameTarget else { return }
        renameTarget = nil
        do {
            try VaultStore.renameFolder(target, to: renameText)
        } catch {
            message = error.localizedDescription
        }
        reload()
    }

    private func deleteSelectedFolder(keepContents: Bool) {
        guard let target = deleteTarget else { return }
        deleteTarget = nil
        do {
            if keepContents {
                try VaultStore.dissolveFolder(target)
            } else {
                try VaultStore.deleteFolderWithContents(target)
            }
        } catch {
            message = error.localizedDescription
        }
        reload()
    }

    /// 回傳移動失敗的項目數
    @discardableResult
    private func performMove(_ items: [URL], to destination: URL) -> Int {
        var firstError: String?
        var failed = 0
        for item in items {
            do {
                try VaultStore.move(item, into: destination)
            } catch {
                failed += 1
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        if let firstError = firstError { message = firstError }
        exitSelection()
        reload()
        return failed
    }

    @MainActor
    private func importPhotos(_ items: [PhotosPickerItem]) async {
        isImporting = true
        importTotal = items.count
        importProgress = 0
        let destination = folderURL
        var failures: [VaultImportError] = []

        // 逐項處理：照片一次只在記憶體中保留一張原圖；影片以檔案方式接收，不讀進記憶體
        for (index, item) in items.enumerated() {
            // 只有「是影片、而且不是照片」才走影片流程（原況照片 Live Photo 仍當照片匯入靜態圖）
            let types = item.supportedContentTypes
            let isVideoItem = types.contains { $0.conforms(to: .movie) } && !types.contains { $0.conforms(to: .image) }
            if isVideoItem {
                if let video = try? await item.loadTransferable(type: VaultVideoFile.self) {
                    let result = await Task.detached(priority: .utility) {
                        VaultStore.storeImportedVideo(at: video.url, into: destination)
                    }.value
                    if case .failure(let error) = result { failures.append(error) }
                } else {
                    failures.append(.unreadable)
                }
            } else if let rawData = try? await item.loadTransferable(type: Data.self) {
                let result = await Task.detached(priority: .utility) {
                    VaultStore.saveOriginalImage(from: rawData, into: destination)
                }.value
                if case .failure(let error) = result { failures.append(error) }
            } else {
                failures.append(.unreadable)
            }
            importProgress = index + 1
        }

        selectedItems = []
        isImporting = false
        reload()
        if !failures.isEmpty {
            message = ImportFailureSummary.message(total: items.count, failures: failures)
        }
    }
}

// MARK: - 小元件

/// 全螢幕檢視：可左右滑動的照片＋影片序列，從 startURL 開始
struct MediaPagerRef: Identifiable {
    let items: [URL]
    let startURL: URL
    var id: URL { startURL }
}

struct ThumbnailView: View {
    let url: URL
    var maxPixel: CGFloat = 320
    @State private var image: UIImage?
    @State private var durationText: String?

    private var accessibilityText: String {
        guard VaultStore.isVideo(url) else { return "照片" }
        if let text = durationText { return "影片，長度 " + text }
        return "影片"
    }

    var body: some View {
        Color.gray.opacity(0.2)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if VaultStore.isVideo(url) {
                    VideoBadge(durationText: durationText, compact: maxPixel <= 160)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityLabel(accessibilityText)
            .task(id: "\(url.path)-\(Int(maxPixel))") {
                let target = url
                let size = maxPixel
                image = await Task.detached(priority: .utility) {
                    VaultStore.thumbnail(for: target, maxPixel: size)
                }.value
                if VaultStore.isVideo(target) {
                    let seconds = await Task.detached(priority: .utility) {
                        VaultStore.videoDuration(for: target)
                    }.value
                    durationText = seconds.map { VaultStore.formatDuration($0) }
                }
            }
    }
}

/// 照片牆上的影片標記：右下角顯示 ▶︎ 與長度（例如 0:42）
struct VideoBadge: View {
    let durationText: String?
    var compact = false

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "play.fill")
                .font(.system(size: compact ? 7 : 9, weight: .bold))
            if let text = durationText {
                Text(text)
                    .font(.system(size: compact ? 9 : 11, weight: .semibold).monospacedDigit())
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, compact ? 3 : 5)
        .padding(.vertical, compact ? 1 : 2)
        .background(Capsule().fill(Color.black.opacity(0.55)))
        .padding(compact ? 2 : 4)
        .allowsHitTesting(false)
    }
}

struct FolderTile: View {
    let name: String
    var columns: Int = GridDensity.defaultColumns

    var body: some View {
        let iconSize = GridDensity.folderIconSize(for: columns)
        let showName = GridDensity.showsFolderName(columns)
        Color.accentColor.opacity(0.12)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                VStack(spacing: columns >= 7 ? 2 : 6) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: iconSize))
                        .foregroundColor(.accentColor)
                    if showName {
                        Text(name)
                            .font(columns >= 5 ? .caption2 : .caption)
                            .foregroundColor(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 4)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: columns >= 7 ? 4 : 8))
            .contentShape(Rectangle())
    }
}

struct SelectionBadge: View {
    let isSelected: Bool
    var columns: Int = GridDensity.defaultColumns

    var body: some View {
        let size = GridDensity.badgeSize(for: columns)
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: size))
            .foregroundColor(isSelected ? .accentColor : .white)
            .background(Circle().fill(Color.black.opacity(isSelected ? 0 : 0.25)))
            .padding(columns >= 7 ? 3 : 6)
    }
}

// MARK: - 拖拉到資料夾

/// 在格狀畫面裡長按照片／影片／資料夾拖到資料夾上放開，就移進該資料夾。
/// 拖拉內容只是一個隨機代號，而且只對本 App 可見（.ownProcess），
/// 不會把檔名或路徑交給其他 App；真正要移動的項目記在這裡。
enum VaultDrag {
    static let typeIdentifier = "com.kunhua.KunPhotoVault.drag-items"

    private static let lock = NSLock()
    private static var pendingToken: String?
    private static var pendingItems: [URL] = []

    /// 拖拉開始時呼叫：記下要移動的項目，回傳給系統的 NSItemProvider
    static func itemProvider(for items: [URL]) -> NSItemProvider {
        let token = UUID().uuidString
        lock.lock()
        pendingToken = token
        pendingItems = items
        lock.unlock()
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: typeIdentifier, visibility: .ownProcess) { completion in
            completion(Data(token.utf8), nil)
            return nil
        }
        provider.suggestedName = items.count > 1 ? "\(items.count) 個項目" : items.first?.lastPathComponent
        return provider
    }

    /// 放開時：用代號取回項目（代號不符就忽略，例如舊的或外部的拖拉）
    static func items(forToken token: String) -> [URL]? {
        lock.lock()
        defer { lock.unlock() }
        guard token == pendingToken else { return nil }
        return pendingItems
    }

    /// 真正需要移動的項目：已經在目的地的（同一資料夾）略過；
    /// 資料夾不可放進自己或自己的子資料夾。
    static func movableItems(_ items: [URL], into destination: URL) -> [URL] {
        items.filter { item in
            !VaultStore.isSameOrDescendant(destination, of: item)
                && !VaultStore.isSamePath(item.deletingLastPathComponent(), destination)
        }
    }

    /// 從放開的 providers 讀出代號，在主執行緒回傳要移動的項目
    static func loadItems(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(typeIdentifier) }) else {
            return false
        }
        _ = provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
            let token = data.flatMap { String(data: $0, encoding: .utf8) }
            DispatchQueue.main.async {
                guard let token = token, let dragged = Self.items(forToken: token), !dragged.isEmpty else { return }
                completion(dragged)
            }
        }
        return true
    }
}

/// 拖拉經過資料夾時的醒目提示
struct DropTargetHighlight: ViewModifier {
    let isTargeted: Bool
    var columns: Int = GridDensity.defaultColumns

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: columns >= 7 ? 4 : 8)
                        .stroke(Color.accentColor, lineWidth: columns >= 7 ? 2 : 3)
                }
            }
            .scaleEffect(isTargeted ? 1.06 : 1)
            .animation(.easeOut(duration: 0.15), value: isTargeted)
    }
}

// MARK: - 「移動到…」目的地選擇

struct MoveDestinationView: View {
    let items: [URL]
    let onPick: (URL) -> Void

    @Environment(\.dismiss) private var dismiss

    private var nodes: [VaultFolderNode] {
        VaultStore.folderTree(under: VaultStore.rootURL)
    }

    /// 目的地是否可用：不能是被移動資料夾本身或其子孫（避免循環），也不能是所有項目目前已在的位置
    private func isValid(_ destination: URL) -> Bool {
        for item in items where VaultStore.isDirectory(item) {
            if VaultStore.isSameOrDescendant(destination, of: item) { return false }
        }
        let allAlreadyThere = items.allSatisfy {
            VaultStore.isSamePath($0.deletingLastPathComponent(), destination)
        }
        return !allAlreadyThere
    }

    var body: some View {
        NavigationStack {
            List {
                row(name: appDisplayName, icon: "tray.full", depth: 0, url: VaultStore.rootURL)
                ForEach(nodes) { node in
                    row(name: node.name, icon: "folder", depth: node.depth, url: node.url)
                }
            }
            .navigationTitle("移動到…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func row(name: String, icon: String, depth: Int, url: URL) -> some View {
        let valid = isValid(url)
        return Button {
            onPick(url)
            dismiss()
        } label: {
            Label(name, systemImage: icon)
                .padding(.leading, CGFloat(depth) * 18)
        }
        .disabled(!valid)
    }
}

// MARK: - 全螢幕大圖快取與預載（左右滑動時，相鄰頁面的圖要先在背景解碼好）

/// 已解碼、縮到「螢幕大小」的全螢幕圖。只放目前頁面附近幾張；NSCache 在記憶體吃緊時會自動丟棄。
/// 解碼一律在背景佇列（ImageIO 縮圖解碼＋preparingForDisplay），主執行緒只負責把現成的圖放上去。
final class FullImageCache {
    static let shared = FullImageCache()

    private let cache = NSCache<NSURL, UIImage>()
    private let lock = NSLock()
    /// 正在解碼的檔案與等待結果的 completion（同一張不會重複解碼）
    private var waiters: [URL: [(UIImage?) -> Void]] = [:]
    private let decodeQueue = DispatchQueue(label: "KunPhotoVault.FullImageDecode", qos: .userInitiated, attributes: .concurrent)

    /// 一般顯示用的最長邊（像素）。由全螢幕元件依螢幕實際像素設定，不會大於 ZoomResolution.basePixel。
    /// 例：iPhone Pro Max 為 2796；比原本固定 3072 少一些像素，更重要的是不再比螢幕大很多。
    private var _displayPixel: CGFloat = 2796
    var displayPixel: CGFloat {
        get { lock.lock(); defer { lock.unlock() }; return _displayPixel }
        set { lock.lock(); _displayPixel = newValue; lock.unlock() }
    }

    private init() {
        cache.countLimit = 7
        cache.totalCostLimit = 160 * 1024 * 1024 // 約 160MB 的解碼後像素
    }

    func cached(_ url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func store(_ image: UIImage, for url: URL) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        cache.setObject(image, forKey: url as NSURL, cost: cost)
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    /// 取圖：有快取就同步回傳（在主執行緒呼叫 completion 之前就回傳），沒有就排入背景解碼，完成後在主執行緒呼叫 completion。
    /// 回傳值：快取命中時的圖（命中時不會再呼叫 completion）。
    @discardableResult
    func image(for url: URL, completion: ((UIImage?) -> Void)?) -> UIImage? {
        if let hit = cached(url) { return hit }
        enqueue(url, completion: completion)
        return nil
    }

    /// 背景預載；已有快取或正在解碼就略過
    func prefetch(_ urls: [URL]) {
        for url in urls where !VaultStore.isVideo(url) && cached(url) == nil {
            enqueue(url, completion: nil)
        }
    }

    private func enqueue(_ url: URL, completion: ((UIImage?) -> Void)?) {
        lock.lock()
        let alreadyRunning = waiters[url] != nil
        var list = waiters[url] ?? []
        if let completion = completion { list.append(completion) }
        waiters[url] = list
        let maxPixel = _displayPixel
        lock.unlock()
        guard !alreadyRunning else { return }

        decodeQueue.async { [weak self] in
            let image: UIImage? = autoreleasepool { () -> UIImage? in
                guard let decoded = VaultStore.fullImage(for: url, maxPixel: maxPixel) else { return nil }
                // 先在背景把點陣圖準備成可直接上螢幕的格式，避免第一次顯示時在主執行緒／render 時再轉換
                return decoded.preparingForDisplay() ?? decoded
            }
            guard let self = self else { return }
            if let image = image { self.store(image, for: url) }
            self.lock.lock()
            let callbacks = self.waiters.removeValue(forKey: url) ?? []
            self.lock.unlock()
            guard !callbacks.isEmpty else { return }
            DispatchQueue.main.async {
                callbacks.forEach { $0(image) }
            }
        }
    }

    /// 依目前螢幕算出一般顯示的最長邊像素（主執行緒）
    @MainActor
    static func screenLongestPixel(for view: UIView?) -> CGFloat {
        let screen = view?.window?.windowScene?.screen
            ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        guard let native = screen?.nativeBounds.size, native.width > 0, native.height > 0 else { return 2796 }
        let longest = max(native.width, native.height)
        return min(max(longest, 1024), ZoomResolution.basePixel)
    }
}

// MARK: - 全螢幕檢視（照片＋影片混合，可左右滑動切換、捏合縮放、分享，下滑關閉）
//
// 1.1 (8) 起不再用 SwiftUI TabView(.page)：翻頁改由 UIKit 的 UIPageViewController 負責。
// - 目前是第幾頁「只」由 UIKit 決定；換頁完成後單向通知 SwiftUI（只更新頁碼、分享、刪除用的 currentURL）。
// - SwiftUI 不會反過來設定頁面，唯一例外是刪除後清單改變，這時直接換成指定頁（不會連跳）。
// - 每次換頁都是使用者手指帶動的原生滑動動畫；SwiftUI 重畫不會打斷 UIKit 的滑動。

struct FullScreenMediaPager: View {
    let onDismiss: () -> Void
    let onDelete: (URL) -> Bool

    /// 本機副本：刪除後直接切到下一張，不用關掉全螢幕
    @State private var items: [URL]
    /// 目前顯示的項目：由 UIKit 翻頁元件單向回報（頁碼、分享、刪除用）
    @State private var currentURL: URL
    @State private var showDeleteConfirm = false
    /// 下滑關閉時往下的距離（只用來淡化背景與上方按鈕；照片本身的位移由 UIKit 處理）
    @State private var dragY: CGFloat = 0
    @State private var showDeleteError = false
    @State private var topSafeInset: CGFloat = ScreenSafeArea.topInset()

    init(items: [URL], startURL: URL, onDismiss: @escaping () -> Void, onDelete: @escaping (URL) -> Bool) {
        _items = State(initialValue: items.contains(startURL) ? items : [startURL])
        self.onDismiss = onDismiss
        self.onDelete = onDelete
        _currentURL = State(initialValue: startURL)
    }

    private var dragOpacity: Double {
        FullScreenDismiss.backgroundOpacity(translationY: dragY)
    }

    private var currentIsVideo: Bool { VaultStore.isVideo(currentURL) }

    private var deleteTitle: String {
        currentIsVideo ? "刪除這部影片？" : "刪除這張照片？"
    }

    var body: some View {
        let currentIndex = items.firstIndex(of: currentURL) ?? 0
        ZStack {
            Color.black
                .opacity(dragOpacity)
                .ignoresSafeArea()

            // 照片與影片依照片牆（或搜尋結果）的順序排成同一串，左右滑動切換（UIKit 翻頁）
            MediaPagerRepresentable(
                items: items,
                currentURL: currentURL,
                onPageChanged: { url in
                    if url != currentURL { currentURL = url }
                },
                onDismissDragChanged: { y in
                    guard !showDeleteConfirm else { return }
                    let next = max(0, y)
                    if next != dragY { dragY = next }
                },
                onDismissDragEnded: { y, predictedY, x in
                    finishDismissDrag(translationY: y, predictedEndY: predictedY, translationX: x)
                }
            )
            .ignoresSafeArea()

            topBar(currentIndex: currentIndex)
                .opacity(dragOpacity)
                .allowsHitTesting(dragY == 0)
        }
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { topSafeInset = ScreenSafeArea.topInset() }
                    .onChange(of: geo.size) { _ in topSafeInset = ScreenSafeArea.topInset() }
            }
        )
        .alert(deleteTitle, isPresented: $showDeleteConfirm) {
            Button("刪除", role: .destructive) { deleteCurrent() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("刪除後無法復原。")
        }
        .alert("無法刪除", isPresented: $showDeleteError) {
            Button("好", role: .cancel) {}
        } message: {
            Text("這個項目刪除失敗，仍保留在保險庫中。")
        }
        .onDisappear {
            FullImageCache.shared.removeAll()
            // 讓其他 App（例如音樂）在離開全螢幕後可以恢復播放
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func topBar(currentIndex: Int) -> some View {
        VStack {
            // 避開瀏海／Dynamic Island／橫向狀態列（背景與翻頁元件使用 ignoresSafeArea，按鈕列必須自己加 inset）
            HStack(spacing: 0) {
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 30))
                        .foregroundColor(.white.opacity(0.9))
                        .padding()
                }
                .accessibilityLabel("關閉")

                Spacer()

                if items.count > 1 {
                    Text("\(currentIndex + 1) / \(items.count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundColor(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.35)))
                }

                Spacer()

                shareButton

                Button {
                    showDeleteConfirm = true
                } label: {
                    Image(systemName: "trash.circle.fill")
                        .font(.system(size: 30))
                        .foregroundColor(.white.opacity(0.9))
                        .padding()
                }
                .accessibilityLabel("刪除")
            }
            .padding(.top, topSafeInset)
            Spacer()
        }
    }

    /// 分享原始檔；HEIC／HEIF 另外提供「轉成 JPEG 分享」給不支援 HEIC 的 App
    @ViewBuilder
    private var shareButton: some View {
        let url = currentURL
        let label = Image(systemName: "square.and.arrow.up.circle.fill")
            .font(.system(size: 30))
            .foregroundColor(.white.opacity(0.9))
            .padding(.vertical)
            .padding(.horizontal, 4)
        if VaultFormats.isHEIF(url) {
            Menu {
                Button {
                    VaultShare.share([url], convertHEIFToJPEG: false)
                } label: {
                    Label("分享原始檔（HEIC）", systemImage: "square.and.arrow.up")
                }
                Button {
                    VaultShare.share([url], convertHEIFToJPEG: true)
                } label: {
                    Label("轉成 JPEG 分享（相容性較高）", systemImage: "photo")
                }
            } label: {
                label
            }
            .accessibilityLabel("分享")
        } else {
            Button {
                VaultShare.share([url], convertHEIFToJPEG: false)
            } label: {
                label
            }
            .accessibilityLabel("分享")
        }
    }

    /// 刪除成功才更新本機清單：移除該項，切到原位置的下一張（刪的是最後一張就切到新的最後一張），清單空了才關閉。
    /// 先算好新清單與新選取，再一起套用；翻頁元件看到清單改變，才會直接換到 currentURL 那一頁。
    private func deleteCurrent() {
        let url = currentURL
        guard let index = items.firstIndex(of: url) else { return }
        guard onDelete(url) else {
            showDeleteError = true
            return
        }
        let remaining = PagerDeletion.remaining(after: index, in: items)
        guard let next = PagerDeletion.nextSelection(afterDeleting: index, remaining: remaining) else {
            onDismiss()
            return
        }
        items = remaining
        currentURL = next
    }

    private func finishDismissDrag(translationY: CGFloat, predictedEndY: CGFloat, translationX: CGFloat) {
        let shouldClose = !showDeleteConfirm && FullScreenDismiss.shouldDismiss(
            translationY: translationY,
            predictedEndY: predictedEndY,
            translationX: translationX
        )
        if shouldClose {
            onDismiss()
        } else {
            withAnimation(.interactiveSpring()) {
                dragY = 0
            }
        }
    }
}

// MARK: - UIKit 翻頁元件（UIPageViewController）

/// SwiftUI 包裝：只把「清單」交給 UIKit；目前頁由 UIKit 擁有，換頁完成後單向回報。
struct MediaPagerRepresentable: UIViewControllerRepresentable {
    let items: [URL]
    let currentURL: URL
    let onPageChanged: (URL) -> Void
    let onDismissDragChanged: (CGFloat) -> Void
    let onDismissDragEnded: (CGFloat, CGFloat, CGFloat) -> Void

    func makeUIViewController(context: Context) -> MediaPagerController {
        let controller = MediaPagerController(items: items, startURL: currentURL)
        apply(to: controller)
        return controller
    }

    func updateUIViewController(_ controller: MediaPagerController, context: Context) {
        apply(to: controller)
        // 只有清單改變（刪除）才會影響 UIKit 的頁面；單純換頁的回報不會被送回去，避免「設兩次 → 連跳兩頁」
        controller.replaceItemsIfChanged(items, current: currentURL)
    }

    private func apply(to controller: MediaPagerController) {
        controller.onPageChanged = onPageChanged
        controller.onDismissDragChanged = onDismissDragChanged
        controller.onDismissDragEnded = onDismissDragEnded
    }
}

/// 每一頁（照片或影片）共同的介面
protocol MediaPageContent: UIViewController {
    var url: URL { get }
    /// 成為目前頁／離開目前頁（離開時照片還原縮放、影片暫停）
    func setActive(_ active: Bool)
}

final class MediaPagerController: UIPageViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    private(set) var items: [URL]
    private(set) var currentURL: URL

    var onPageChanged: ((URL) -> Void)?
    var onDismissDragChanged: ((CGFloat) -> Void)?
    var onDismissDragEnded: ((CGFloat, CGFloat, CGFloat) -> Void)?

    /// UIPageViewController 內部負責左右滑動的 UIScrollView（下滑關閉時暫停它）
    private weak var pagingScrollView: UIScrollView?

    init(items: [URL], startURL: URL) {
        self.items = items.isEmpty ? [startURL] : items
        self.currentURL = startURL
        super.init(transitionStyle: .scroll,
                   navigationOrientation: .horizontal,
                   options: [.interPageSpacing: 16])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        dataSource = self
        delegate = self
        pagingScrollView = view.subviews.compactMap { $0 as? UIScrollView }.first
        FullImageCache.shared.displayPixel = FullImageCache.screenLongestPixel(for: view)
        let first = makePage(for: currentURL)
        setViewControllers([first as UIViewController], direction: .forward, animated: false)
        first.setActive(true)
        prefetchNeighbors()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 有 window 之後再以實際螢幕校正一次
        FullImageCache.shared.displayPixel = FullImageCache.screenLongestPixel(for: view)
    }

    // MARK: 清單改變（刪除）

    func replaceItemsIfChanged(_ newItems: [URL], current: URL) {
        guard newItems != items, !newItems.isEmpty else { return }
        items = newItems
        let target = newItems.contains(current) ? current : newItems[0]
        currentURL = target
        (viewControllers ?? []).compactMap { $0 as? MediaPageContent }.forEach { $0.setActive(false) }
        let page = makePage(for: target)
        setViewControllers([page as UIViewController], direction: .forward, animated: false)
        page.setActive(true)
        prefetchNeighbors()
    }

    // MARK: 頁面建立

    private func makePage(for url: URL) -> MediaPageContent {
        if VaultStore.isVideo(url) {
            let page = VideoPageController(url: url)
            page.pager = self
            return page
        }
        let page = PhotoPageController(url: url)
        page.pager = self
        return page
    }

    private func index(of controller: UIViewController) -> Int? {
        guard let page = controller as? MediaPageContent else { return nil }
        return items.firstIndex(of: page.url)
    }

    // MARK: UIPageViewControllerDataSource

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let i = index(of: viewController), i > 0 else { return nil }
        return makePage(for: items[i - 1])
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let i = index(of: viewController), i + 1 < items.count else { return nil }
        return makePage(for: items[i + 1])
    }

    // MARK: UIPageViewControllerDelegate

    func pageViewController(_ pageViewController: UIPageViewController,
                            didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController],
                            transitionCompleted completed: Bool) {
        // 以「實際顯示中的頁」為準（快速連續滑動時也不會累加或少算）
        guard let page = viewControllers?.first as? MediaPageContent else { return }
        for previous in previousViewControllers where previous !== page {
            (previous as? MediaPageContent)?.setActive(false)
        }
        page.setActive(true)
        guard page.url != currentURL else { return }
        currentURL = page.url
        prefetchNeighbors()
        onPageChanged?(page.url) // 單向回報給 SwiftUI
    }

    /// 背景先解碼目前頁面前後各 2 張（最近的先）
    private func prefetchNeighbors() {
        guard let index = items.firstIndex(of: currentURL) else { return }
        let order = [index + 1, index - 1, index + 2, index - 2].filter { items.indices.contains($0) }
        FullImageCache.shared.prefetch(order.map { items[$0] })
    }

    // MARK: 下滑關閉（由頁面上的手勢呼叫）

    fileprivate func dismissPanBegan() {
        // 下滑關閉進行中不要同時左右翻頁
        pagingScrollView?.isScrollEnabled = false
    }

    fileprivate func dismissPanChanged(_ translationY: CGFloat) {
        let y = max(0, translationY)
        view.transform = CGAffineTransform(translationX: 0, y: y)
        onDismissDragChanged?(y)
    }

    fileprivate func dismissPanEnded(translationY: CGFloat, predictedEndY: CGFloat, translationX: CGFloat) {
        pagingScrollView?.isScrollEnabled = true
        let willClose = FullScreenDismiss.shouldDismiss(
            translationY: translationY,
            predictedEndY: predictedEndY,
            translationX: translationX
        )
        if !willClose {
            UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.view.transform = .identity
            }
        }
        onDismissDragEnded?(translationY, predictedEndY, translationX)
    }
}

/// 下滑關閉手勢：只有「往下為主」才開始；不和外層左右翻頁同時辨識（之前的版本允許同時辨識，
/// 左右滑時只要帶一點往下，就會一邊翻頁一邊改 SwiftUI 狀態，造成跳頁、灰底、按鈕變半透明）。
final class VerticalDismissPan: NSObject, UIGestureRecognizerDelegate {
    let recognizer = UIPanGestureRecognizer()
    var canBegin: () -> Bool = { true }
    var onBegan: (() -> Void)?
    var onChanged: ((CGFloat) -> Void)?
    var onEnded: ((CGFloat, CGFloat, CGFloat) -> Void)?
    private weak var hostView: UIView?

    init(attachTo view: UIView) {
        hostView = view
        super.init()
        recognizer.addTarget(self, action: #selector(handle(_:)))
        recognizer.delegate = self
        recognizer.maximumNumberOfTouches = 1
        view.addGestureRecognizer(recognizer)
    }

    @objc private func handle(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: nil)
        switch pan.state {
        case .began:
            onBegan?()
            onChanged?(translation.y)
        case .changed:
            onChanged?(translation.y)
        case .ended, .cancelled, .failed:
            let velocity = pan.velocity(in: nil)
            // 約略換算 SwiftUI predictedEndTranslation（以目前速度再滑 0.25 秒）
            let predictedY = translation.y + velocity.y * 0.25
            onEnded?(translation.y, predictedY, translation.x)
        default:
            break
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === recognizer, canBegin() else { return false }
        let t = recognizer.translation(in: hostView)
        let v = recognizer.velocity(in: hostView)
        // 明確往下為主（垂直至少是水平的 1.3 倍）才開始
        if t.y != 0 || t.x != 0 {
            return t.y > 0 && t.y > abs(t.x) * 1.3
        }
        return v.y > 0 && v.y > abs(v.x) * 1.3
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // 外層翻頁（其他 UIScrollView 的拖曳）一律不同時；自己這一頁的捏合／點兩下可以同時
        if let scrollView = otherGestureRecognizer.view as? UIScrollView, scrollView !== hostView {
            return false
        }
        return otherGestureRecognizer.view === hostView
    }

    /// 外層翻頁的拖曳要等這個手勢判定「不是往下」才開始：往下滑時不會先被翻頁搶走，
    /// 左右滑時這個手勢一移動就判定失敗，翻頁幾乎沒有延遲。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let scrollView = otherGestureRecognizer.view as? UIScrollView, scrollView !== hostView else { return false }
        return otherGestureRecognizer === scrollView.panGestureRecognizer
    }
}

/// 全螢幕單張照片頁：UIScrollView 捏合／雙擊縮放；圖在背景解碼成螢幕大小
final class PhotoPageController: UIViewController, MediaPageContent {
    let url: URL
    weak var pager: MediaPagerController?

    private let zoomView = ZoomingImageScrollView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let failureLabel = UILabel()
    private var dismissPan: VerticalDismissPan?

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        zoomView.frame = view.bounds
        zoomView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        zoomView.sourceURL = url
        view.addSubview(zoomView)

        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        failureLabel.text = "⚠︎\n無法開啟這張照片"
        failureLabel.numberOfLines = 0
        failureLabel.textAlignment = .center
        failureLabel.textColor = UIColor.white.withAlphaComponent(0.7)
        failureLabel.font = .preferredFont(forTextStyle: .subheadline)
        failureLabel.isHidden = true
        failureLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(failureLabel)

        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            failureLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            failureLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        let pan = VerticalDismissPan(attachTo: zoomView)
        pan.canBegin = { [weak self] in !(self?.zoomView.isZoomed ?? true) }
        pan.onBegan = { [weak self] in self?.pager?.dismissPanBegan() }
        pan.onChanged = { [weak self] y in self?.pager?.dismissPanChanged(y) }
        pan.onEnded = { [weak self] y, predicted, x in
            self?.pager?.dismissPanEnded(translationY: y, predictedEndY: predicted, translationX: x)
        }
        dismissPan = pan

        loadImage()
    }

    private func loadImage() {
        let target = url
        if let hit = FullImageCache.shared.image(for: target, completion: { [weak self] image in
            guard let self = self, self.url == target else { return }
            self.spinner.stopAnimating()
            if let image = image {
                self.zoomView.image = image
            } else {
                self.failureLabel.isHidden = false
            }
        }) {
            zoomView.image = hit
        } else {
            spinner.startAnimating()
        }
    }

    func setActive(_ active: Bool) {
        guard isViewLoaded else { return }
        if !active {
            // 滑到別頁時，把這頁的縮放還原，並釋放放大用的高解析圖
            zoomView.resetZoom(animated: false)
            zoomView.dropSharperImage()
        }
    }
}

/// 全螢幕影片頁：沿用 SwiftUI 的 FullScreenVideoPage（AVKit VideoPlayer）
final class VideoPageController: UIViewController, MediaPageContent {
    let url: URL
    weak var pager: MediaPagerController?

    private var isActive = false
    private lazy var hosting = UIHostingController(rootView: makeRoot())
    private var dismissPan: VerticalDismissPan?

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 這個頁面在安全區域內，所以上方只要留按鈕列的高度
    private func makeRoot() -> FullScreenVideoPage {
        FullScreenVideoPage(url: url, isActive: isActive, topChrome: 52)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(hosting)
        hosting.view.backgroundColor = .clear
        hosting.view.frame = view.bounds
        hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hosting.view)
        hosting.didMove(toParent: self)

        let pan = VerticalDismissPan(attachTo: view)
        pan.onBegan = { [weak self] in self?.pager?.dismissPanBegan() }
        pan.onChanged = { [weak self] y in self?.pager?.dismissPanChanged(y) }
        pan.onEnded = { [weak self] y, predicted, x in
            self?.pager?.dismissPanEnded(translationY: y, predictedEndY: predicted, translationX: x)
        }
        dismissPan = pan
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        hosting.rootView = makeRoot()
    }
}

// MARK: - 捏合縮放（UIScrollView：原生捏合、雙擊放大、放大後拖曳平移）
//
// 縮放比例 = 1 時，內容不比畫面大，UIScrollView 不會吃掉水平滑動，外層 UIPageViewController 照常左右換頁；
// 放大後水平拖曳變成平移照片。下滑關閉由頁面上的 VerticalDismissPan 處理（只在比例 = 1 且往下為主時）。

final class ZoomingImageScrollView: UIScrollView, UIScrollViewDelegate {
    static let maxZoom: CGFloat = 5
    static let doubleTapZoom: CGFloat = 2.5

    let imageView = UIImageView()
    var onZoomChanged: ((Bool) -> Void)?

    private var lastLayoutSize: CGSize = .zero
    private var wasZoomed = false

    /// 放大時用來載入更清楚版本的原檔路徑
    var sourceURL: URL? {
        didSet {
            guard sourceURL != oldValue else { return }
            originalPixel = nil
            dropSharperImage()
        }
    }

    /// 一般顯示用的圖（最長邊約等於螢幕像素）
    var image: UIImage? {
        didSet {
            guard image !== oldValue else { return }
            sharperPixel = 0
            loadGeneration += 1
            imageView.image = image
            lastLayoutSize = .zero
            setNeedsLayout()
        }
    }

    /// 已換上的高解析圖最長邊（0 = 沒有）
    private var sharperPixel: CGFloat = 0
    private var originalPixel: CGFloat?
    private var loadGeneration = 0
    private var isLoadingSharper = false

    var isZoomed: Bool { zoomScale > minimumZoomScale + 0.01 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        backgroundColor = .clear
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        bouncesZoom = true
        minimumZoomScale = 1
        maximumZoomScale = Self.maxZoom
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastLayoutSize, bounds.width > 0, bounds.height > 0 {
            // 首次顯示或旋轉：回到 1 倍，重新以「完整顯示」大小擺放
            lastLayoutSize = bounds.size
            zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: fittedSize())
            contentSize = imageView.frame.size
        }
        centerImage()
    }

    private func fittedSize() -> CGSize {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return bounds.size }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// 照片比畫面小的方向置中（Apple PhotoScroller 範例的做法）
    private func centerImage() {
        var frame = imageView.frame
        frame.origin.x = frame.width < bounds.width ? (bounds.width - frame.width) / 2 : 0
        frame.origin.y = frame.height < bounds.height ? (bounds.height - frame.height) / 2 : 0
        imageView.frame = frame
    }

    func resetZoom(animated: Bool) {
        guard isZoomed else { return }
        setZoomScale(minimumZoomScale, animated: animated)
    }

    /// 換回一般解析度的圖，釋放記憶體（imageView 的框不變，畫面不會跳）
    func dropSharperImage() {
        loadGeneration += 1
        isLoadingSharper = false
        guard sharperPixel > 0 else { return }
        sharperPixel = 0
        imageView.image = image
    }

    private var loadedPixel: CGFloat {
        if sharperPixel > 0 { return sharperPixel }
        guard let size = image?.size else { return 0 }
        return max(size.width * (image?.scale ?? 1), size.height * (image?.scale ?? 1))
    }

    /// 放大停下來後，依放大倍率決定要不要載入更清楚的版本。
    /// 讀原圖尺寸與解碼都在背景執行（之前讀檔頭是在主執行緒）。
    private func requestSharperImageIfNeeded() {
        guard let url = sourceURL, !isLoadingSharper, image != nil, isZoomed else { return }
        let fitted = imageView.bounds.size // 未縮放的框（bounds 不受 zoom transform 影響）
        let fittedLongest = max(fitted.width, fitted.height)
        let displayScale = traitCollection.displayScale
        let zoom = zoomScale
        let loaded = loadedPixel
        let knownOriginal = originalPixel

        isLoadingSharper = true
        let generation = loadGeneration
        Task { @MainActor [weak self] in
            let result: (original: CGFloat, image: UIImage?) = await Task.detached(priority: .userInitiated) { () -> (original: CGFloat, image: UIImage?) in
                let original = knownOriginal ?? (VaultStore.pixelSize(for: url).map { max($0.width, $0.height) } ?? 0)
                guard let target = ZoomResolution.targetPixel(
                    fittedLongestPoints: fittedLongest,
                    displayScale: displayScale,
                    zoomScale: zoom,
                    loadedPixel: loaded,
                    originalPixel: original
                ) else { return (original, nil) }
                let sharper = autoreleasepool { VaultStore.fullImage(for: url, maxPixel: target) }
                return (original, sharper)
            }.value
            guard let self = self, generation == self.loadGeneration else { return }
            self.isLoadingSharper = false
            guard self.sourceURL == url else { return }
            self.originalPixel = result.original
            guard let sharper = result.image, self.isZoomed else { return }
            self.sharperPixel = max(sharper.size.width, sharper.size.height)
            self.imageView.image = sharper
        }
    }

    // MARK: UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
        let zoomed = isZoomed
        if zoomed != wasZoomed {
            wasZoomed = zoomed
            onZoomChanged?(zoomed)
            if !zoomed { dropSharperImage() }
        }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        requestSharperImageIfNeeded()
    }

    // MARK: 手勢

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if isZoomed {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let point = recognizer.location(in: imageView)
            let width = bounds.width / Self.doubleTapZoom
            let height = bounds.height / Self.doubleTapZoom
            zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
        }
    }
}

// MARK: - 分享（系統分享選單，例如 LINE；由使用者主動操作，不經過任何伺服器）

enum VaultShare {
    struct Prepared {
        let files: [URL]
        let tempFolder: URL?
    }

    /// convertHEIFToJPEG = true 時，HEIC／HEIF 先轉成暫存 JPEG（保留 EXIF 與方向），分享完就刪除
    @MainActor
    static func share(_ urls: [URL], convertHEIFToJPEG: Bool) {
        guard !urls.isEmpty else { return }
        Task { @MainActor in
            let prepared = await Task.detached(priority: .userInitiated) {
                prepare(urls, convertHEIFToJPEG: convertHEIFToJPEG)
            }.value
            present(prepared)
        }
    }

    static func prepare(_ urls: [URL], convertHEIFToJPEG: Bool) -> Prepared {
        guard convertHEIFToJPEG, urls.contains(where: { VaultFormats.isHEIF($0) }) else {
            return Prepared(files: urls, tempFolder: nil)
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShareExport-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        for url in urls {
            if VaultFormats.isHEIF(url),
               let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let jpeg = VaultFormats.writeJPEG(
                   from: source,
                   to: folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".jpg")
               ) {
                files.append(jpeg)
            } else {
                files.append(url)
            }
        }
        return Prepared(files: files, tempFolder: folder)
    }

    @MainActor
    private static func present(_ prepared: Prepared) {
        guard let top = topViewController() else {
            if let folder = prepared.tempFolder { try? FileManager.default.removeItem(at: folder) }
            return
        }
        let controller = UIActivityViewController(activityItems: prepared.files, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            if let folder = prepared.tempFolder {
                try? FileManager.default.removeItem(at: folder)
            }
        }
        if let popover = controller.popoverPresentationController {
            // iPad 需要錨點，放在畫面下方中央
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 80, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

/// 全螢幕影片：AVKit VideoPlayer。成為目前頁面時自動播放，滑走就暫停，離開畫面就釋放播放器
struct FullScreenVideoPage: View {
    let url: URL
    let isActive: Bool
    /// 上方關閉／分享／刪除列佔去的高度（含安全區域），避免蓋住播放器控制鈕。不再寫死 60。
    var topChrome: CGFloat = 52

    @State private var player: AVPlayer?
    @State private var poster: UIImage?

    var body: some View {
        ZStack {
            if let player = player {
                VideoPlayer(player: player)
            } else if let poster = poster {
                Image(uiImage: poster)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        // 上方留給關閉／分享／刪除按鈕，高度依安全區域計算
        .padding(.top, topChrome)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            let target = url
            poster = await Task.detached(priority: .userInitiated) {
                VaultStore.thumbnail(for: target, maxPixel: 400)
            }.value
        }
        .onAppear {
            if isActive { startPlayback() }
        }
        .onChange(of: isActive) { active in
            if active {
                startPlayback()
            } else {
                player?.pause()
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private func startPlayback() {
        // .playback：靜音開關打開時也能聽到影片聲音（與系統「照片」相同）
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if player == nil {
            player = AVPlayer(url: url)
        }
        player?.play()
    }
}
