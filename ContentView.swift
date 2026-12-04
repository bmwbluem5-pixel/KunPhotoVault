import SwiftUI
import PhotosUI
import UIKit
import ImageIO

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
    static let photoExtensions: Set<String> = ["jpg", "jpeg"]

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
            } else if photoExtensions.contains(url.pathExtension.lowercased()) {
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

    private static var cachedThumbnailKeys = Set<String>()

    /// 遞迴收集 items 底下所有照片路徑（資料夾會往下走）
    static func photoURLs(under items: [URL]) -> [URL] {
        var result: [URL] = []
        for item in items {
            if isDirectory(item) {
                let entries = list(in: item)
                result.append(contentsOf: photoURLs(under: entries.photos + entries.folders))
            } else if photoExtensions.contains(item.pathExtension.lowercased()) {
                result.append(item)
            }
        }
        return result
    }

    static func markThumbnailCached(for url: URL) {
        cachedThumbnailKeys.insert(url.path)
    }

    static func isThumbnailCached(for url: URL) -> Bool {
        cachedThumbnailKeys.contains(url.path)
    }

    static func evictThumbnail(for url: URL) {
        cachedThumbnailKeys.remove(url.path)
        evictSearchMeta(for: url)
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

    /// 將原始影像資料轉成 JPEG 存入指定資料夾。autoreleasepool 讓大量匯入時每張圖的暫存記憶體即時釋放。
    /// 優先用 ImageIO 寫入，盡量保留 EXIF（拍攝日期、相機型號）。失敗則退回 UIImage 重編碼（會失去 EXIF）。
    /// 檔名仍用 UUID，以保持與 Build 1 相同的儲存方式、避免原檔名衝突。
    static func saveJPEG(from rawData: Data, into directory: URL) -> Bool {
        autoreleasepool {
            let fileURL = directory.appendingPathComponent("\(UUID().uuidString).jpg")
            if saveJPEGPreservingMetadata(rawData, to: fileURL) {
                return true
            }
            guard let image = UIImage(data: rawData),
                  let jpegData = image.jpegData(compressionQuality: 0.9) else {
                return false
            }
            do {
                try jpegData.write(to: fileURL, options: [.atomic])
                return true
            } catch {
                return false
            }
        }
    }

    private static func saveJPEGPreservingMetadata(_ rawData: Data, to fileURL: URL) -> Bool {
        #if canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let destination = CGImageDestinationCreateWithURL(fileURL as CFURL, "public.jpeg" as CFString, 1, nil) else {
            return false
        }
        var props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        props[kCGImageDestinationLossyCompressionQuality] = 0.9
        CGImageDestinationAddImage(destination, cgImage, props as CFDictionary)
        return CGImageDestinationFinalize(destination)
        #else
        return false
        #endif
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
        markThumbnailCached(for: url)
        return image
    }
}

// MARK: - 根畫面

struct ContentView: View {
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            VaultFolderView(folderURL: VaultStore.rootURL, isRoot: true, searchText: $searchText)
        }
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜尋檔名、資料夾或日期"
        )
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

    @State private var fullScreenPhoto: PhotoRef?

    @State private var isSelecting = false
    @State private var selection: Set<URL> = []

    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renameTarget: URL?
    @State private var renameText = ""
    @State private var deleteTarget: URL?
    @State private var showMoveSheet = false
    @State private var moveItems: [URL] = []
    @State private var showBatchDelete = false
    @State private var photoToDelete: URL?
    @State private var message: String?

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
            return "\(searchResults.count) 張結果"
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
                FullScreenPhotoView(
                    photoURL: photo.url,
                    onDismiss: { fullScreenPhoto = nil },
                    onDelete: { deletePhoto(photo.url, dismissFullScreen: true) }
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
            .alert("刪除這張照片？", isPresented: photoDeleteBinding) {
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
                    Text("匯入中 \(importProgress) / \(importTotal)…")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .padding(.top, 8)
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
            VStack(spacing: 12) {
                ProgressView()
                Text("正在搜尋保險庫…")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        } else if searchResults.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 40))
                    .foregroundColor(.secondary)
                Text("找不到符合「\(activeSearchQuery)」的照片")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("目前可搜檔名、資料夾名稱、拍攝或匯入日期（例如 2026、12月、2026-12），以及相機型號。尚不支援依照片內容搜尋，因此「鬆餅」只有檔名或資料夾名稱含這幾個字時才找得到。")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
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
            fullScreenPhoto = PhotoRef(url: record.url)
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

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text(isRoot ? "尚未儲存任何照片" : "這個資料夾是空的")
                .font(.headline)
            Text("點擊右上角「＋」從相簿複製照片到保險庫（可一次選取任意數量）。要用「選取」一次移動或刪除多張照片，資料夾請從「⋯」選單新增。原圖刪除也不受影響。")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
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
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                VaultFolderView(folderURL: folder, isRoot: false, searchText: $searchText)
            } label: {
                FolderTile(name: folder.lastPathComponent, columns: resolvedColumns)
            }
            .buttonStyle(.plain)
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
        }
    }

    @ViewBuilder
    private func photoCell(_ photo: URL) -> some View {
        Button {
            if isSelecting {
                toggleSelection(photo)
            } else {
                fullScreenPhoto = PhotoRef(url: photo)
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
                PhotosPicker(
                    selection: $selectedItems,
                    maxSelectionCount: nil, // nil = 不限張數（Build 1 為 10 張）
                    matching: .images
                ) {
                    if isImporting {
                        ProgressView()
                    } else {
                        Image(systemName: "plus")
                    }
                }
                .disabled(isImporting)
                Menu {
                    Button {
                        newFolderName = ""
                        showNewFolder = true
                    } label: {
                        Label("新增資料夾", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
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

    private var deleteDialogTitle: String {
        "刪除資料夾「\(deleteTarget?.lastPathComponent ?? "")」？"
    }

    private var deleteDialogMessage: String {
        guard let target = deleteTarget else { return "" }
        let counts = VaultStore.countContents(of: target)
        if counts.photos == 0 && counts.folders == 0 { return "這個資料夾是空的。" }
        return "裡面共有 \(counts.photos) 張照片、\(counts.folders) 個子資料夾。刪除內容後無法復原。"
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
            parts.append("\(selectedPhotos.count) 張照片")
        }
        if !selectedFolders.isEmpty {
            var folderPart = "\(selectedFolders.count) 個資料夾"
            if nestedPhotos > 0 || nestedFolders > 0 {
                folderPart += "（內含 \(nestedPhotos) 張照片、\(nestedFolders) 個子資料夾）"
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

    private func performMove(_ items: [URL], to destination: URL) {
        var firstError: String?
        for item in items {
            do {
                try VaultStore.move(item, into: destination)
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        if let firstError = firstError { message = firstError }
        exitSelection()
        reload()
    }

    @MainActor
    private func importPhotos(_ items: [PhotosPickerItem]) async {
        isImporting = true
        importTotal = items.count
        importProgress = 0
        let destination = folderURL
        var failed = 0

        // 逐張處理：一次只在記憶體中保留一張原圖，選取再多張也不會暴增
        for (index, item) in items.enumerated() {
            if let rawData = try? await item.loadTransferable(type: Data.self) {
                let saved = await Task.detached(priority: .utility) {
                    VaultStore.saveJPEG(from: rawData, into: destination)
                }.value
                if !saved { failed += 1 }
            } else {
                failed += 1
            }
            importProgress = index + 1
        }

        selectedItems = []
        isImporting = false
        reload()
        if failed > 0 {
            message = "有 \(failed) 張照片無法匯入（格式不支援或讀取失敗），其餘 \(items.count - failed) 張已成功匯入。"
        }
    }
}

// MARK: - 小元件

struct PhotoRef: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ThumbnailView: View {
    let url: URL
    var maxPixel: CGFloat = 320
    @State private var image: UIImage?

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
            .clipped()
            .contentShape(Rectangle())
            .task(id: "\(url.path)-\(Int(maxPixel))") {
                let target = url
                let size = maxPixel
                image = await Task.detached(priority: .utility) {
                    VaultStore.thumbnail(for: target, maxPixel: size)
                }.value
            }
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

// MARK: - 全螢幕檢視

struct FullScreenPhotoView: View {
    let photoURL: URL
    let onDismiss: () -> Void
    let onDelete: () -> Void

    @State private var showDeleteConfirm = false
    @State private var dragOffset: CGSize = .zero

    private var dragOpacity: Double {
        FullScreenDismiss.backgroundOpacity(translationY: dragOffset.height)
    }

    var body: some View {
        ZStack {
            Color.black
                .opacity(dragOpacity)
                .ignoresSafeArea()

            if let uiImage = UIImage(contentsOfFile: photoURL.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .offset(dragOffset)
                    .gesture(dismissDrag)
            }

            VStack {
                HStack {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 30))
                            .foregroundColor(.white.opacity(0.9))
                            .padding()
                    }
                    .accessibilityLabel("關閉")

                    Spacer()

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
                Spacer()
            }
            .opacity(dragOpacity)
            .allowsHitTesting(dragOffset == .zero)
        }
        .alert("刪除這張照片？", isPresented: $showDeleteConfirm) {
            Button("刪除", role: .destructive, action: onDelete)
            Button("取消", role: .cancel) {}
        } message: {
            Text("刪除後無法復原。")
        }
    }

    private var dismissDrag: some Gesture {
        DragGesture()
            .onChanged { value in
                guard !showDeleteConfirm else { return }
                dragOffset = value.translation
            }
            .onEnded { value in
                let shouldClose = FullScreenDismiss.shouldDismiss(
                    translationY: value.translation.height,
                    predictedEndY: value.predictedEndTranslation.height,
                    translationX: value.translation.width
                )
                if shouldClose {
                    onDismiss()
                } else {
                    withAnimation(.interactiveSpring()) {
                        dragOffset = .zero
                    }
                }
            }
    }
}
