import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

public enum SidebarDestination: Hashable, Identifiable, Sendable {
    case overview
    case allTypes
    case category(FileCategory)
    case byApp
    case urlSchemes

    public var id: String {
        switch self {
        case .overview: return "overview"
        case .allTypes: return "all"
        case .category(let cat): return "cat_\(cat.rawValue)"
        case .byApp: return "by_app"
        case .urlSchemes: return "url_schemes"
        }
    }

    public var title: String {
        switch self {
        case .overview: return "概览"
        case .allTypes: return "全部文件类型"
        case .category(let cat): return cat.title
        case .byApp: return "按应用管理"
        case .urlSchemes: return "链接协议"
        }
    }

    public var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .allTypes: return "doc.on.doc"
        case .category(let cat): return cat.systemImage
        case .byApp: return "app.badge.checkmark"
        case .urlSchemes: return "link"
        }
    }

    public var tintColor: Color {
        switch self {
        case .overview: return .blue
        case .allTypes: return .indigo
        case .category(let cat): return cat.accentColor
        case .byApp: return .purple
        case .urlSchemes: return .cyan
        }
    }

    public static func from(persistedID: String) -> SidebarDestination? {
        switch persistedID {
        case "overview": return .overview
        case "all": return .allTypes
        case "by_app": return .byApp
        case "url_schemes": return .urlSchemes
        default:
            if persistedID.hasPrefix("cat_") {
                let raw = String(persistedID.dropFirst(4))
                if let cat = FileCategory(rawValue: raw) {
                    return .category(cat)
                }
            }
            return nil
        }
    }
}

public enum FileCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case office
    case pdfAndEbook
    case markdownAndText
    case configAndScript
    case code
    case video
    case audio
    case archive
    case imageAndDesign
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .office: return "办公文档"
        case .pdfAndEbook: return "PDF 与电子书"
        case .markdownAndText: return "Markdown 与文本"
        case .configAndScript: return "配置与脚本"
        case .code: return "代码开发"
        case .video: return "视频"
        case .audio: return "音频"
        case .archive: return "压缩包"
        case .imageAndDesign: return "图片与设计"
        case .custom: return "自定义添加"
        }
    }

    public var systemImage: String {
        switch self {
        case .office: return "doc.richtext"
        case .pdfAndEbook: return "book.pages"
        case .markdownAndText: return "doc.text"
        case .configAndScript: return "gearshape.2"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .video: return "film"
        case .audio: return "music.note"
        case .archive: return "archivebox"
        case .imageAndDesign: return "photo"
        case .custom: return "star"
        }
    }

    public var accentColor: Color {
        switch self {
        case .office: return .blue
        case .pdfAndEbook: return .red
        case .markdownAndText: return .teal
        case .configAndScript: return .orange
        case .code: return .indigo
        case .video: return .pink
        case .audio: return .green
        case .archive: return .brown
        case .imageAndDesign: return .cyan
        case .custom: return .purple
        }
    }
}

public enum URLSchemeCategory: String, CaseIterable, Identifiable, Sendable {
    case webAndMail
    case developer
    case mediaAndOther
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .webAndMail: return "网页、邮件与日程"
        case .developer: return "开发、终端与远程"
        case .mediaAndOther: return "通讯与下载"
        case .custom: return "自定义协议"
        }
    }

    public var systemImage: String {
        switch self {
        case .webAndMail: return "globe"
        case .developer: return "terminal"
        case .mediaAndOther: return "arrow.down.circle"
        case .custom: return "star"
        }
    }
}

public enum ExtensionFilterMode: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case assigned = "已设默认"
    case unassigned = "未设置"
    case multiCandidate = "多个可选"
    case sharedUTI = "共享 UTI"

    public var id: String { rawValue }
}

public enum ExtensionSortMode: String, CaseIterable, Identifiable, Sendable {
    case categoryOrder = "默认顺序"
    case alphabetical = "按扩展名 A-Z"
    case byAppName = "按默认应用"

    public var id: String { rawValue }
}

public struct AppInfo: Identifiable, Hashable, Sendable {
    public let url: URL
    public let bundleID: String
    public let name: String
    public let version: String?

    public var id: String { url.standardizedFileURL.path }

    public var isSystemApp: Bool {
        url.path.hasPrefix("/System/")
    }

    public init(url: URL, bundleID: String, name: String, version: String? = nil) {
        self.url = url.standardizedFileURL
        self.bundleID = bundleID
        self.name = name
        self.version = version
    }

    public static func from(url: URL) -> AppInfo {
        let std = url.standardizedFileURL
        let bundle = Bundle(url: std)
        let bundleID = bundle?.bundleIdentifier ?? std.lastPathComponent

        let localizedDisplay =
            (bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle?.localizedInfoDictionary?["CFBundleName"] as? String)
        let baseDisplay =
            (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
        let fmDisplay = FileManager.default
            .displayName(atPath: std.path)
            .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])

        let candidateName = [localizedDisplay, baseDisplay, fmDisplay]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? std.deletingPathExtension().lastPathComponent

        let displayName: String
        if fmDisplay.count > candidateName.count,
           fmDisplay.contains(" "),
           fmDisplay.localizedCaseInsensitiveContains(candidateName) {
            displayName = fmDisplay
        } else {
            displayName = candidateName
        }

        let version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

        return AppInfo(url: std, bundleID: bundleID, name: displayName, version: version)
    }
}

public struct ExtensionSpec: Identifiable, Hashable, Sendable {
    public let ext: String
    public let description: String
    public let category: FileCategory

    public var id: String { ext }

    public init(ext: String, description: String, category: FileCategory) {
        self.ext = ext
        self.description = description
        self.category = category
    }
}

public struct ExtensionBinding: Identifiable, Hashable, Sendable {
    public let spec: ExtensionSpec
    public let utType: UTType?
    public let utiIdentifier: String
    public let preferredMIMEType: String?
    public let supertypes: [String]
    public let isDynamicUTI: Bool
    public let currentApp: AppInfo?
    public let candidateApps: [AppInfo]

    public var id: String { spec.ext }

    public init(
        spec: ExtensionSpec,
        utType: UTType?,
        utiIdentifier: String,
        preferredMIMEType: String?,
        supertypes: [String],
        isDynamicUTI: Bool,
        currentApp: AppInfo?,
        candidateApps: [AppInfo]
    ) {
        self.spec = spec
        self.utType = utType
        self.utiIdentifier = utiIdentifier
        self.preferredMIMEType = preferredMIMEType
        self.supertypes = supertypes
        self.isDynamicUTI = isDynamicUTI
        self.currentApp = currentApp
        self.candidateApps = candidateApps
    }
}

public struct URLSchemeSpec: Identifiable, Hashable, Sendable {
    public let scheme: String
    public let description: String
    public let sampleURL: String
    public let category: URLSchemeCategory

    public var id: String { scheme }

    public init(scheme: String, description: String, sampleURL: String, category: URLSchemeCategory) {
        self.scheme = scheme
        self.description = description
        self.sampleURL = sampleURL
        self.category = category
    }
}

public struct URLSchemeBinding: Identifiable, Hashable, Sendable {
    public let spec: URLSchemeSpec
    public let currentApp: AppInfo?
    public let candidateApps: [AppInfo]

    public var id: String { spec.scheme }

    public init(spec: URLSchemeSpec, currentApp: AppInfo?, candidateApps: [AppInfo]) {
        self.spec = spec
        self.currentApp = currentApp
        self.candidateApps = candidateApps
    }
}

public struct DroppedFileInspection: Identifiable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let ext: String
    public let fileSize: Int64?
    public let utType: UTType?
    public let utiIdentifier: String
    public let fileSpecificApp: AppInfo?
    public let globalDefaultApp: AppInfo?
    public let candidateApps: [AppInfo]
    public let hasOpenWithXattr: Bool

    public init(
        id: UUID = UUID(),
        fileURL: URL,
        ext: String,
        fileSize: Int64?,
        utType: UTType?,
        utiIdentifier: String,
        fileSpecificApp: AppInfo?,
        globalDefaultApp: AppInfo?,
        candidateApps: [AppInfo],
        hasOpenWithXattr: Bool
    ) {
        self.id = id
        self.fileURL = fileURL
        self.ext = ext
        self.fileSize = fileSize
        self.utType = utType
        self.utiIdentifier = utiIdentifier
        self.fileSpecificApp = fileSpecificApp
        self.globalDefaultApp = globalDefaultApp
        self.candidateApps = candidateApps
        self.hasOpenWithXattr = hasOpenWithXattr
    }

    public var hasPerFileOverride: Bool {
        if hasOpenWithXattr {
            return true
        }
        guard let f = fileSpecificApp, let g = globalDefaultApp else { return false }
        return f.bundleID != g.bundleID
    }
}

public struct DefaultAppsBackup: Codable, Sendable {
    public let exportedAt: String
    public let extensions: [String: String]
    public let urlSchemes: [String: String]

    public init(exportedAt: String, extensions: [String: String], urlSchemes: [String: String]) {
        self.exportedAt = exportedAt
        self.extensions = extensions
        self.urlSchemes = urlSchemes
    }

    // Backward-compatible decoding for older backups that might omit urlSchemes or exportedAt
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.exportedAt = try container.decodeIfPresent(String.self, forKey: .exportedAt) ?? "未知时间"
        self.extensions = try container.decodeIfPresent([String: String].self, forKey: .extensions) ?? [:]
        self.urlSchemes = try container.decodeIfPresent([String: String].self, forKey: .urlSchemes) ?? [:]
    }
}

public struct ChangeHistoryItem: Identifiable, Hashable, Sendable {
    public enum TargetKind: Hashable, Sendable {
        case fileExtension(ext: String, uti: String)
        case urlScheme(scheme: String)
    }

    public let id: UUID
    public let timestamp: Date
    public let kind: TargetKind
    public let displayLabel: String
    public let previousApp: AppInfo?
    public let newApp: AppInfo

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        kind: TargetKind,
        displayLabel: String,
        previousApp: AppInfo?,
        newApp: AppInfo
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.displayLabel = displayLabel
        self.previousApp = previousApp
        self.newApp = newApp
    }
}

public struct BatchProgress: Equatable, Sendable {
    public let title: String
    public let completedGroups: Int
    public let totalGroups: Int
    public let affectedSuffixCount: Int

    public init(title: String, completedGroups: Int, totalGroups: Int, affectedSuffixCount: Int) {
        self.title = title
        self.completedGroups = completedGroups
        self.totalGroups = totalGroups
        self.affectedSuffixCount = affectedSuffixCount
    }

    public var fraction: Double {
        guard totalGroups > 0 else { return 0 }
        return min(1, max(0, Double(completedGroups) / Double(totalGroups)))
    }
}

public struct ToastMessage: Identifiable, Equatable, Sendable {
    public enum Style: Sendable {
        case success
        case warning
        case error
        case info
    }

    public let id: UUID
    public let style: Style
    public let text: String
    public let undoHistoryID: UUID?

    public init(id: UUID = UUID(), style: Style, text: String, undoHistoryID: UUID? = nil) {
        self.id = id
        self.style = style
        self.text = text
        self.undoHistoryID = undoHistoryID
    }
}

public enum BuiltinCatalog {
    public static let extensions: [ExtensionSpec] = [
        // 办公文档
        .init(ext: "doc", description: "Word 文档 (旧版)", category: .office),
        .init(ext: "docx", description: "Word 文档", category: .office),
        .init(ext: "wps", description: "WPS 文字文档", category: .office),
        .init(ext: "rtf", description: "富文本文档", category: .office),
        .init(ext: "odt", description: "OpenDocument 文本文档", category: .office),
        .init(ext: "xls", description: "Excel 表格 (旧版)", category: .office),
        .init(ext: "xlsx", description: "Excel 表格", category: .office),
        .init(ext: "et", description: "WPS 表格", category: .office),
        .init(ext: "csv", description: "CSV 逗号分隔表格", category: .office),
        .init(ext: "tsv", description: "TSV 制表符分隔表格", category: .office),
        .init(ext: "ppt", description: "PowerPoint 演示文稿 (旧版)", category: .office),
        .init(ext: "pptx", description: "PowerPoint 演示文稿", category: .office),
        .init(ext: "pages", description: "Apple Pages 文稿", category: .office),
        .init(ext: "numbers", description: "Apple Numbers 表格", category: .office),
        .init(ext: "key", description: "Apple Keynote 讲演", category: .office),
        .init(ext: "ics", description: "日历事件文件", category: .office),

        // PDF 与电子书
        .init(ext: "pdf", description: "PDF 文档", category: .pdfAndEbook),
        .init(ext: "epub", description: "EPUB 电子书", category: .pdfAndEbook),
        .init(ext: "mobi", description: "MOBI 电子书", category: .pdfAndEbook),
        .init(ext: "azw3", description: "Kindle AZW3 电子书", category: .pdfAndEbook),
        .init(ext: "djvu", description: "DjVu 扫描文档", category: .pdfAndEbook),

        // Markdown 与文本
        .init(ext: "md", description: "Markdown 文档", category: .markdownAndText),
        .init(ext: "markdown", description: "Markdown 文档", category: .markdownAndText),
        .init(ext: "mdown", description: "Markdown 文档", category: .markdownAndText),
        .init(ext: "mkd", description: "Markdown 文档", category: .markdownAndText),
        .init(ext: "txt", description: "纯文本文件", category: .markdownAndText),
        .init(ext: "log", description: "日志文件", category: .markdownAndText),
        .init(ext: "tex", description: "LaTeX 文档", category: .markdownAndText),
        .init(ext: "bib", description: "BibTeX 参考文献", category: .markdownAndText),
        .init(ext: "srt", description: "SRT 字幕文件", category: .markdownAndText),
        .init(ext: "vtt", description: "WebVTT 字幕文件", category: .markdownAndText),

        // 配置与脚本
        .init(ext: "json", description: "JSON 数据/配置", category: .configAndScript),
        .init(ext: "yaml", description: "YAML 配置", category: .configAndScript),
        .init(ext: "yml", description: "YAML 配置", category: .configAndScript),
        .init(ext: "toml", description: "TOML 配置", category: .configAndScript),
        .init(ext: "xml", description: "XML 文档", category: .configAndScript),
        .init(ext: "plist", description: "macOS 属性列表", category: .configAndScript),
        .init(ext: "ini", description: "INI 配置文件", category: .configAndScript),
        .init(ext: "conf", description: "Conf 配置文件", category: .configAndScript),
        .init(ext: "cfg", description: "CFG 配置文件", category: .configAndScript),
        .init(ext: "env", description: "环境变量配置", category: .configAndScript),
        .init(ext: "sh", description: "Shell 脚本", category: .configAndScript),
        .init(ext: "zsh", description: "Zsh 脚本", category: .configAndScript),
        .init(ext: "bash", description: "Bash 脚本", category: .configAndScript),

        // 代码开发
        .init(ext: "py", description: "Python 源码", category: .code),
        .init(ext: "ipynb", description: "Jupyter Notebook", category: .code),
        .init(ext: "js", description: "JavaScript 源码", category: .code),
        .init(ext: "mjs", description: "ES Module 源码", category: .code),
        .init(ext: "ts", description: "TS（注意：macOS 默认映射为 MPEG-2 视频流）", category: .code),
        .init(ext: "jsx", description: "JSX 源码", category: .code),
        .init(ext: "tsx", description: "TSX 源码", category: .code),
        .init(ext: "vue", description: "Vue 单文件组件", category: .code),
        .init(ext: "svelte", description: "Svelte 组件", category: .code),
        .init(ext: "html", description: "HTML 网页", category: .code),
        .init(ext: "css", description: "CSS 样式表", category: .code),
        .init(ext: "scss", description: "SCSS 样式表", category: .code),
        .init(ext: "sql", description: "SQL 脚本", category: .code),
        .init(ext: "sqlite", description: "SQLite 数据库", category: .code),
        .init(ext: "java", description: "Java 源码", category: .code),
        .init(ext: "kt", description: "Kotlin 源码", category: .code),
        .init(ext: "swift", description: "Swift 源码", category: .code),
        .init(ext: "go", description: "Go 源码", category: .code),
        .init(ext: "rs", description: "Rust 源码", category: .code),
        .init(ext: "c", description: "C 源码", category: .code),
        .init(ext: "h", description: "C/C++ 头文件", category: .code),
        .init(ext: "cpp", description: "C++ 源码", category: .code),
        .init(ext: "rb", description: "Ruby 源码", category: .code),
        .init(ext: "php", description: "PHP 源码", category: .code),

        // 视频
        .init(ext: "mp4", description: "MP4 视频", category: .video),
        .init(ext: "mkv", description: "MKV 视频", category: .video),
        .init(ext: "mov", description: "QuickTime 视频", category: .video),
        .init(ext: "avi", description: "AVI 视频", category: .video),
        .init(ext: "webm", description: "WebM 视频", category: .video),
        .init(ext: "flv", description: "FLV 视频", category: .video),
        .init(ext: "m4v", description: "M4V 视频", category: .video),
        .init(ext: "wmv", description: "WMV 视频", category: .video),
        .init(ext: "rmvb", description: "RMVB 视频", category: .video),

        // 音频
        .init(ext: "mp3", description: "MP3 音频", category: .audio),
        .init(ext: "flac", description: "FLAC 无损音频", category: .audio),
        .init(ext: "wav", description: "WAV 音频", category: .audio),
        .init(ext: "m4a", description: "M4A 音频", category: .audio),
        .init(ext: "aac", description: "AAC 音频", category: .audio),
        .init(ext: "ogg", description: "OGG 音频", category: .audio),
        .init(ext: "opus", description: "Opus 音频", category: .audio),
        .init(ext: "aiff", description: "AIFF 无损音频", category: .audio),

        // 压缩包
        .init(ext: "zip", description: "ZIP 压缩包", category: .archive),
        .init(ext: "rar", description: "RAR 压缩包", category: .archive),
        .init(ext: "7z", description: "7-Zip 压缩包", category: .archive),
        .init(ext: "tar", description: "TAR 归档", category: .archive),
        .init(ext: "gz", description: "GZip 压缩包", category: .archive),
        .init(ext: "tgz", description: "Tar.GZ 压缩包", category: .archive),
        .init(ext: "bz2", description: "BZip2 压缩包", category: .archive),
        .init(ext: "xz", description: "XZ 压缩包", category: .archive),
        .init(ext: "zst", description: "Zstandard 压缩包", category: .archive),
        .init(ext: "iso", description: "ISO 光盘镜像", category: .archive),

        // 图片与设计
        .init(ext: "png", description: "PNG 图片", category: .imageAndDesign),
        .init(ext: "jpg", description: "JPEG 图片", category: .imageAndDesign),
        .init(ext: "jpeg", description: "JPEG 图片", category: .imageAndDesign),
        .init(ext: "webp", description: "WebP 图片", category: .imageAndDesign),
        .init(ext: "avif", description: "AVIF 现代图片", category: .imageAndDesign),
        .init(ext: "heic", description: "HEIC 苹果照片", category: .imageAndDesign),
        .init(ext: "gif", description: "GIF 动图", category: .imageAndDesign),
        .init(ext: "svg", description: "SVG 矢量图", category: .imageAndDesign),
        .init(ext: "tiff", description: "TIFF 高质量图片", category: .imageAndDesign),
        .init(ext: "psd", description: "Photoshop 工程", category: .imageAndDesign),
        .init(ext: "ai", description: "Illustrator 矢量工程", category: .imageAndDesign),
        .init(ext: "fig", description: "Figma 设计文件", category: .imageAndDesign),
        .init(ext: "sketch", description: "Sketch 设计文件", category: .imageAndDesign),
        .init(ext: "drawio", description: "draw.io 流程图", category: .imageAndDesign),
        .init(ext: "blend", description: "Blender 3D 工程", category: .imageAndDesign),
    ]

    public static let urlSchemes: [URLSchemeSpec] = [
        // 网页、邮件与日程
        .init(scheme: "https", description: "默认网页浏览器 (HTTPS)", sampleURL: "https://example.com", category: .webAndMail),
        .init(scheme: "http", description: "网页链接 (HTTP)", sampleURL: "http://example.com", category: .webAndMail),
        .init(scheme: "mailto", description: "默认邮件客户端", sampleURL: "mailto:test@example.com", category: .webAndMail),
        .init(scheme: "feed", description: "RSS / Atom 订阅链接", sampleURL: "feed://example.com/rss.xml", category: .webAndMail),
        .init(scheme: "webcal", description: "订阅网络日历", sampleURL: "webcal://example.com/calendar.ics", category: .webAndMail),

        // 开发、终端与远程
        .init(scheme: "ssh", description: "SSH 终端连接", sampleURL: "ssh://localhost", category: .developer),
        .init(scheme: "sftp", description: "SFTP 安全文件传输", sampleURL: "sftp://example.com", category: .developer),
        .init(scheme: "ftp", description: "FTP 文件链接", sampleURL: "ftp://example.com", category: .developer),
        .init(scheme: "smb", description: "SMB 局域网共享", sampleURL: "smb://localhost", category: .developer),
        .init(scheme: "vnc", description: "VNC 远程桌面", sampleURL: "vnc://localhost", category: .developer),
        .init(scheme: "git", description: "Git 仓库链接", sampleURL: "git://example.com/repo.git", category: .developer),

        // 通讯与下载
        .init(scheme: "tel", description: "电话拨号链接", sampleURL: "tel:+1234567890", category: .mediaAndOther),
        .init(scheme: "magnet", description: "磁力下载链接", sampleURL: "magnet:?xt=urn:btih:0000000000000000000000000000000000000000", category: .mediaAndOther),
    ]
}

public enum AssociationKey {
    public static func fileExtension(_ input: String) -> String? {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !key.isEmpty, !key.contains("/"), !key.contains(":"),
              key.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else { return nil }
        return key
    }

    public static func scheme(_ input: String) -> String? {
        var key = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.hasSuffix("://") { key.removeLast(3) }
        else if key.hasSuffix(":") { key.removeLast() }
        guard key.range(of: "^[a-z][a-z0-9+.-]*$", options: .regularExpression) != nil else { return nil }
        return key
    }
}
