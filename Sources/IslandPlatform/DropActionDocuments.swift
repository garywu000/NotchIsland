import AppKit
import CoreGraphics
import Darwin
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision
import IslandCore

enum DropActionDocuments {
    static func convert(_ url: URL, preset: ImagePreset, expected: FolderWatcher.Sample? = nil,
                        write: (_ name: String, _ encode: (URL) throws -> Void) throws -> URL) throws -> URL {
        let data = try readDocument(url, expected: expected)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) else {
            throw DropActionError("Couldn't read \(url.lastPathComponent) as an image.")
        }
        if preset.format == .same, CGImageSourceGetCount(source) > 1 {
            if preset.id == ImagePreset.compressed.id {
                let name = FileNaming.converted(url.lastPathComponent, preset: preset, preservingFormat: true)
                return try write(name) { try compressFrames(source, type: type, preset: preset, to: $0) }
            }
            throw DropActionError("This preset can’t resize multi-frame images: \(url.lastPathComponent).")
        }
        guard let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = sourceProperties[kCGImagePropertyPixelWidth] as? Int,
              let height = sourceProperties[kCGImagePropertyPixelHeight] as? Int else {
            throw DropActionError("Couldn't read \(url.lastPathComponent) as an image.")
        }
        let longest = max(width, height)
        let scaled = Double(longest) * (preset.scale ?? 1)
        let limit = preset.maxPixel.map { min(longest, $0) }
            ?? (scaled.isFinite && scaled > 0 && scaled < Double(Int.max) ? max(1, Int(scaled.rounded())) : 0)
        guard limit > 0 else { throw DropActionError("Invalid image size.") }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw DropActionError("Couldn't decode \(url.lastPathComponent).")
        }
        if limit > longest {
            let scale = CGFloat(limit) / CGFloat(longest)
            let size = CGSize(width: (CGFloat(image.width) * scale).rounded(), height: (CGFloat(image.height) * scale).rounded())
            image = try raster(width: max(1, Int(size.width)), height: max(1, Int(size.height))) { context, rect in
                context.interpolationQuality = .high
                context.draw(image, in: rect)
            }
        }
        try Task.checkCancellation()

        var resolvedPreset = preset
        if preset.id == ImagePreset.compressed.id, preset.format == .same,
           let inputType = UTType(type as String), inputType.conforms(to: .png) || inputType.conforms(to: .tiff),
           !(sourceProperties[kCGImagePropertyHasAlpha] as? Bool ?? hasAlpha(image)) {
            resolvedPreset.format = .jpeg
        }
        let outputType: CFString = switch resolvedPreset.format {
        case .jpeg: UTType.jpeg.identifier as CFString
        case .png: UTType.png.identifier as CFString
        case .heic: UTType.heic.identifier as CFString
        case .same: type
        }
        var properties = preset.stripMetadata ? [:] : sourceProperties
        properties[kCGImagePropertyOrientation] = 1
        properties[kCGImagePropertyPixelWidth] = image.width
        properties[kCGImagePropertyPixelHeight] = image.height
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = image.width
            exif[kCGImagePropertyExifPixelYDimension] = image.height
            properties[kCGImagePropertyExifDictionary] = exif
        }
        if outputType == UTType.jpeg.identifier as CFString || outputType == UTType.heic.identifier as CFString {
            properties[kCGImageDestinationLossyCompressionQuality] = preset.quality.isFinite ? min(1, max(0, preset.quality)) : 0.85
        }
        let name = FileNaming.converted(url.lastPathComponent, preset: resolvedPreset, preservingFormat: true)
        return try write(name) { output in
            guard let destination = CGImageDestinationCreateWithURL(output as CFURL, outputType, 1, nil) else {
                throw DropActionError("Couldn't create \(output.lastPathComponent).")
            }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                throw DropActionError("Couldn't write \(output.lastPathComponent).")
            }
        }
    }

    private static func compressFrames(_ source: CGImageSource, type: CFString, preset: ImagePreset, to output: URL) throws {
        let count = CGImageSourceGetCount(source)
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type, count, nil) else {
            throw DropActionError("Couldn't create \(output.lastPathComponent).")
        }
        let timing: (dictionary: CFString, loop: CFString, delay: CFString, unclamped: CFString)? = switch type as String {
        case UTType.gif.identifier:
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFLoopCount, kCGImagePropertyGIFDelayTime, kCGImagePropertyGIFUnclampedDelayTime)
        case UTType.png.identifier:
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGLoopCount, kCGImagePropertyAPNGDelayTime, kCGImagePropertyAPNGUnclampedDelayTime)
        case "public.heics", UTType.heic.identifier:
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSLoopCount, kCGImagePropertyHEICSDelayTime, kCGImagePropertyHEICSUnclampedDelayTime)
        default: nil
        }
        if let timing, let container = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
           let animation = container[timing.dictionary] as? [CFString: Any], let loopCount = animation[timing.loop] {
            CGImageDestinationSetProperties(destination, [timing.dictionary: [timing.loop: loopCount]] as CFDictionary)
        }
        for index in 0..<count {
            try Task.checkCancellation()
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil),
                  let original = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
                throw DropActionError("Couldn't decode frame \(index + 1) of \(output.lastPathComponent).")
            }
            var properties = preset.stripMetadata ? [:] : original
            properties[kCGImagePropertyOrientation] = original[kCGImagePropertyOrientation]
            if type as String == UTType.tiff.identifier {
                // A single JPEG cannot hold multiple TIFF pages. Compress them losslessly in TIFF.
                var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
                tiff[kCGImagePropertyTIFFCompression] = 5 // LZW
                tiff[kCGImagePropertyTIFFOrientation] = original[kCGImagePropertyOrientation]
                properties[kCGImagePropertyTIFFDictionary] = tiff
            }
            if let timing, let frame = original[timing.dictionary] as? [CFString: Any] {
                properties[timing.dictionary] = frame.filter { $0.key == timing.delay || $0.key == timing.unclamped }
            }
            if type as String == "public.heics" || type as String == UTType.heic.identifier {
                properties[kCGImageDestinationLossyCompressionQuality] = preset.quality
            }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination),
              let encoded = CGImageSourceCreateWithURL(output as CFURL, nil),
              CGImageSourceGetCount(encoded) == count else {
            throw DropActionError("Couldn't preserve every frame in \(output.lastPathComponent).")
        }
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }

    static func recognize(_ urls: [URL], expected: FolderWatcher.Sample? = nil) async throws -> String {
        var text: [String] = []
        for url in urls {
            try Task.checkCancellation()
            let data = try readDocument(url, expected: expected)
            if isPDF(url, data: data) {
                guard let provider = CGDataProvider(data: data as CFData),
                      let document = CGPDFDocument(provider), document.numberOfPages > 0, document.isUnlocked else {
                    throw DropActionError("Couldn't read \(url.lastPathComponent) as a PDF.")
                }
                for number in 1...document.numberOfPages {
                    try Task.checkCancellation()
                    guard let page = document.page(at: number) else {
                        throw DropActionError("Couldn't read page \(number) of \(url.lastPathComponent).")
                    }
                    let bounds = page.getBoxRect(.cropBox)
                    guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else {
                        throw DropActionError("Invalid page size in \(url.lastPathComponent).")
                    }
                    let scale = min(2.5, 3000 / max(bounds.width, bounds.height))
                    let sideways = abs(page.rotationAngle) % 180 == 90
                    let width = Int(ceil((sideways ? bounds.height : bounds.width) * scale))
                    let height = Int(ceil((sideways ? bounds.width : bounds.height) * scale))
                    let image = try raster(width: width, height: height) { context, rect in
                        context.setFillColor(CGColor(gray: 1, alpha: 1))
                        context.fill(rect)
                        context.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
                        context.drawPDFPage(page)
                    }
                    text.append(try await recognize(VNImageRequestHandler(cgImage: image)))
                }
            } else {
                let source = CGImageSourceCreateWithData(data as CFData, nil)
                let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
                let value = properties?[kCGImagePropertyOrientation] as? UInt32 ?? 1
                let orientation = CGImagePropertyOrientation(rawValue: value) ?? .up
                text.append(try await recognize(VNImageRequestHandler(data: data, orientation: orientation)))
            }
        }
        try Task.checkCancellation()
        return text.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func recognize(_ handler: VNImageRequestHandler) async throws -> String {
        try Task.checkCancellation()
        // The worker owns the request. Only Vision's cancellation API is called from another task.
        nonisolated(unsafe) let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return try await withTaskCancellationHandler {
            try handler.perform([request])
            try Task.checkCancellation()
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        } onCancel: {
            request.cancel()
        }
    }

    static func combinePDF(_ urls: [URL], at output: URL, expected: FolderWatcher.Sample? = nil) throws {
        let result = PDFDocument()
        for url in urls {
            try Task.checkCancellation()
            let data = try readDocument(url, expected: expected)
            if isPDF(url, data: data) {
                guard let source = PDFDocument(data: data), !source.isLocked, source.pageCount > 0 else {
                    throw DropActionError("Couldn't read \(url.lastPathComponent) as a PDF.")
                }
                for index in 0..<source.pageCount {
                    try Task.checkCancellation()
                    guard let page = source.page(at: index) else {
                        throw DropActionError("Couldn't read page \(index + 1) of \(url.lastPathComponent).")
                    }
                    result.insert(page, at: result.pageCount)
                }
            } else {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int,
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true,
                          kCGImageSourceThumbnailMaxPixelSize: max(width, height),
                      ] as CFDictionary),
                      let page = PDFPage(image: NSImage(cgImage: image, size: .zero)) else {
                    throw DropActionError("Couldn't make a PDF page from \(url.lastPathComponent).")
                }
                result.insert(page, at: result.pageCount)
            }
        }
        try Task.checkCancellation()
        guard result.write(to: output) else { throw DropActionError("Couldn't write the combined PDF.") }
    }

    /// Keep the validated descriptor for all reads so a path replacement cannot reopen a special file.
    static func openRegularFile(_ url: URL, expected: FolderWatcher.Sample? = nil) throws -> FileHandle {
        let flags = O_RDONLY | O_NONBLOCK | O_CLOEXEC
        let descriptor = open(url.path, expected == nil ? flags : flags | O_NOFOLLOW)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw DropActionError("Expected a regular file at \(url.lastPathComponent).")
        }
        try expected?.check(FolderWatcher.Sample(info), at: url)
        return handle
    }

    private static func readDocument(_ url: URL, expected: FolderWatcher.Sample?) throws -> Data {
        let handle = try openRegularFile(url, expected: expected)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            data.append(chunk)
        }
        var info = stat()
        if let expected {
            try expected.check(fstat(handle.fileDescriptor, &info) == 0 ? FolderWatcher.Sample(info) : nil, at: url)
        }
        return data
    }

    private static func isPDF(_ url: URL, data: Data) -> Bool {
        url.pathExtension.lowercased() == "pdf" || data.starts(with: "%PDF-".utf8)
    }

    private static func raster(width: Int, height: Int, draw: (CGContext, CGRect) -> Void) throws -> CGImage {
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw DropActionError("Couldn't render an image.")
        }
        draw(context, CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { throw DropActionError("Couldn't render an image.") }
        return image
    }
}
