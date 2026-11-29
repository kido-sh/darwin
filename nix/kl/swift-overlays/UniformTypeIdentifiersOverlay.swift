/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible UniformTypeIdentifiers overlay
 * (UTType value type + Foundation.URLResourceValues.contentType).
 */

import Foundation

private struct _UTBuiltin {
  let ext: String?
  let mime: String?
  let parents: [String]
}

private let _kUTTable: [String: _UTBuiltin] = [
  "public.item":                  _UTBuiltin(ext: nil, mime: nil, parents: []),
  "public.content":               _UTBuiltin(ext: nil, mime: nil, parents: []),
  "public.composite-content":     _UTBuiltin(ext: nil, mime: nil, parents: ["public.content"]),
  "public.data":                  _UTBuiltin(ext: nil, mime: "application/octet-stream", parents: ["public.item"]),
  "public.database":              _UTBuiltin(ext: nil, mime: nil, parents: ["public.data"]),
  "public.directory":             _UTBuiltin(ext: nil, mime: nil, parents: ["public.item"]),
  "public.folder":                _UTBuiltin(ext: nil, mime: nil, parents: ["public.directory"]),
  "public.symlink":               _UTBuiltin(ext: nil, mime: nil, parents: ["public.item"]),
  "public.url":                   _UTBuiltin(ext: nil, mime: nil, parents: ["public.data"]),
  "public.file-url":              _UTBuiltin(ext: nil, mime: nil, parents: ["public.url"]),
  "public.text":                  _UTBuiltin(ext: nil, mime: "text/plain", parents: ["public.data", "public.content"]),
  "public.plain-text":            _UTBuiltin(ext: "txt", mime: "text/plain", parents: ["public.text"]),
  "public.utf8-plain-text":       _UTBuiltin(ext: "txt", mime: "text/plain", parents: ["public.plain-text"]),
  "public.utf16-plain-text":      _UTBuiltin(ext: "txt", mime: "text/plain", parents: ["public.plain-text"]),
  "public.source-code":           _UTBuiltin(ext: nil, mime: "text/plain", parents: ["public.plain-text"]),
  "public.json":                  _UTBuiltin(ext: "json", mime: "application/json", parents: ["public.text"]),
  "public.xml":                   _UTBuiltin(ext: "xml", mime: "application/xml", parents: ["public.text"]),
  "public.yaml":                  _UTBuiltin(ext: "yaml", mime: "application/x-yaml", parents: ["public.text"]),
  "public.html":                  _UTBuiltin(ext: "html", mime: "text/html", parents: ["public.text"]),
  "public.image":                 _UTBuiltin(ext: nil, mime: "image/*", parents: ["public.data", "public.content"]),
  "public.png":                   _UTBuiltin(ext: "png", mime: "image/png", parents: ["public.image"]),
  "public.jpeg":                  _UTBuiltin(ext: "jpeg", mime: "image/jpeg", parents: ["public.image"]),
  "com.compuserve.gif":           _UTBuiltin(ext: "gif", mime: "image/gif", parents: ["public.image"]),
  "public.tiff":                  _UTBuiltin(ext: "tiff", mime: "image/tiff", parents: ["public.image"]),
  "public.heif":                  _UTBuiltin(ext: "heif", mime: "image/heif", parents: ["public.image"]),
  "public.heic":                  _UTBuiltin(ext: "heic", mime: "image/heic", parents: ["public.heif"]),
  "org.webmproject.webp":         _UTBuiltin(ext: "webp", mime: "image/webp", parents: ["public.image"]),
  "public.svg-image":             _UTBuiltin(ext: "svg", mime: "image/svg+xml", parents: ["public.image", "public.xml"]),
  "com.adobe.pdf":                _UTBuiltin(ext: "pdf", mime: "application/pdf", parents: ["public.data", "public.composite-content"]),
  "public.archive":               _UTBuiltin(ext: nil, mime: nil, parents: ["public.data"]),
  "public.zip-archive":           _UTBuiltin(ext: "zip", mime: "application/zip", parents: ["public.archive"]),
  "org.gnu.gnu-zip-archive":      _UTBuiltin(ext: "gz", mime: "application/gzip", parents: ["public.archive"]),
  "public.executable":            _UTBuiltin(ext: nil, mime: nil, parents: ["public.item"]),
  "public.unix-executable":       _UTBuiltin(ext: nil, mime: nil, parents: ["public.executable", "public.data"]),
  "com.apple.application":        _UTBuiltin(ext: nil, mime: nil, parents: ["public.executable"]),
  "com.apple.application-bundle": _UTBuiltin(ext: "app", mime: nil, parents: ["com.apple.application", "public.directory"]),
  "public.shell-script":          _UTBuiltin(ext: "sh", mime: "text/x-shellscript", parents: ["public.source-code"]),
  "public.log":                   _UTBuiltin(ext: "log", mime: "text/plain", parents: ["public.plain-text"]),
]

private let _kExtToIdent: [String: String] = [
  "png":  "public.png",
  "jpg":  "public.jpeg",
  "jpeg": "public.jpeg",
  "gif":  "com.compuserve.gif",
  "tif":  "public.tiff",
  "tiff": "public.tiff",
  "heic": "public.heic",
  "heif": "public.heif",
  "webp": "org.webmproject.webp",
  "svg":  "public.svg-image",
  "txt":  "public.plain-text",
  "text": "public.plain-text",
  "md":   "public.plain-text",
  "json": "public.json",
  "xml":  "public.xml",
  "yaml": "public.yaml",
  "yml":  "public.yaml",
  "html": "public.html",
  "htm":  "public.html",
  "pdf":  "com.adobe.pdf",
  "zip":  "public.zip-archive",
  "gz":   "org.gnu.gnu-zip-archive",
  "sh":   "public.shell-script",
  "log":  "public.log",
  "app":  "com.apple.application-bundle",
]

public struct UTType: Equatable, Hashable, Sendable {
  internal let _identifier: String
  internal let _preferredExt: String?
  internal let _preferredMIME: String?
  internal let _parents: [String]
  internal let _isDynamic: Bool

  internal init(
    _id identifier: String,
    ext: String?,
    mime: String?,
    parents: [String],
    isDynamic: Bool
  ) {
    self._identifier = identifier
    self._preferredExt = ext
    self._preferredMIME = mime
    self._parents = parents
    self._isDynamic = isDynamic
  }

  public init?(_ identifier: String) {
    guard !identifier.isEmpty else { return nil }
    if let entry = _kUTTable[identifier] {
      self.init(_id: identifier, ext: entry.ext, mime: entry.mime, parents: entry.parents, isDynamic: false)
    } else {
      self.init(_id: identifier, ext: nil, mime: nil, parents: [], isDynamic: identifier.hasPrefix("dyn."))
    }
  }

  public init(exportedAs identifier: String, conformingTo parentType: UTType? = nil) {
    let p = parentType.map { [$0.identifier] } ?? (_kUTTable[identifier]?.parents ?? ["public.data"])
    self.init(
      _id: identifier,
      ext: _kUTTable[identifier]?.ext,
      mime: _kUTTable[identifier]?.mime,
      parents: p,
      isDynamic: false
    )
  }

  public init?(filenameExtension: String, conformingTo supertype: UTType = .data) {
    guard !filenameExtension.isEmpty else { return nil }
    let lowered = filenameExtension.lowercased()
    if let ident = _kExtToIdent[lowered], let found = UTType(ident), found.conforms(to: supertype) {
      self = found
      return
    }
    self.init(
      _id: "dyn.ext.\(lowered)",
      ext: lowered,
      mime: nil,
      parents: [supertype.identifier],
      isDynamic: true
    )
  }

  public var identifier: String { return _identifier }
  public var preferredFilenameExtension: String? { return _preferredExt }
  public var preferredMIMEType: String? { return _preferredMIME }
  public var isDynamic: Bool { return _isDynamic }
  public var isDeclared: Bool { return !_isDynamic }

  public func conforms(to type: UTType) -> Bool {
    if _identifier == type._identifier {
      return true
    }
    var visited: Set<String> = [_identifier]
    var queue: [String] = _parents
    if let entry = _kUTTable[_identifier] {
      queue.append(contentsOf: entry.parents)
    }
    var head = 0
    while head < queue.count {
      let cur = queue[head]
      head += 1
      if cur == type._identifier {
        return true
      }
      if visited.contains(cur) {
        continue
      }
      visited.insert(cur)
      if let entry = _kUTTable[cur] {
        queue.append(contentsOf: entry.parents)
      }
    }
    return false
  }

  public static func == (lhs: UTType, rhs: UTType) -> Bool {
    return lhs._identifier == rhs._identifier
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(_identifier)
  }

  public static var item: UTType { return UTType("public.item")! }
  public static var content: UTType { return UTType("public.content")! }
  public static var compositeContent: UTType { return UTType("public.composite-content")! }
  public static var data: UTType { return UTType("public.data")! }
  public static var database: UTType { return UTType("public.database")! }
  public static var directory: UTType { return UTType("public.directory")! }
  public static var folder: UTType { return UTType("public.folder")! }
  public static var symbolicLink: UTType { return UTType("public.symlink")! }
  public static var url: UTType { return UTType("public.url")! }
  public static var fileURL: UTType { return UTType("public.file-url")! }
  public static var text: UTType { return UTType("public.text")! }
  public static var plainText: UTType { return UTType("public.plain-text")! }
  public static var utf8PlainText: UTType { return UTType("public.utf8-plain-text")! }
  public static var utf16PlainText: UTType { return UTType("public.utf16-plain-text")! }
  public static var sourceCode: UTType { return UTType("public.source-code")! }
  public static var json: UTType { return UTType("public.json")! }
  public static var xml: UTType { return UTType("public.xml")! }
  public static var yaml: UTType { return UTType("public.yaml")! }
  public static var html: UTType { return UTType("public.html")! }
  public static var image: UTType { return UTType("public.image")! }
  public static var png: UTType { return UTType("public.png")! }
  public static var jpeg: UTType { return UTType("public.jpeg")! }
  public static var gif: UTType { return UTType("com.compuserve.gif")! }
  public static var tiff: UTType { return UTType("public.tiff")! }
  public static var heic: UTType { return UTType("public.heic")! }
  public static var heif: UTType { return UTType("public.heif")! }
  public static var webP: UTType { return UTType("org.webmproject.webp")! }
  public static var svg: UTType { return UTType("public.svg-image")! }
  public static var pdf: UTType { return UTType("com.adobe.pdf")! }
  public static var archive: UTType { return UTType("public.archive")! }
  public static var zip: UTType { return UTType("public.zip-archive")! }
  public static var gzip: UTType { return UTType("org.gnu.gnu-zip-archive")! }
  public static var executable: UTType { return UTType("public.executable")! }
  public static var unixExecutable: UTType { return UTType("public.unix-executable")! }
  public static var application: UTType { return UTType("com.apple.application")! }
  public static var applicationBundle: UTType { return UTType("com.apple.application-bundle")! }
  public static var shellScript: UTType { return UTType("public.shell-script")! }
  public static var log: UTType { return UTType("public.log")! }
}

extension URLResourceValues {
  public var contentType: UTType? {
    guard let ext = self._kidoPathExtension, !ext.isEmpty else {
      return nil
    }
    return UTType(filenameExtension: ext)
  }
}
