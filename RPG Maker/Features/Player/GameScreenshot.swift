//
//  GameScreenshot.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import UIKit

/// Small pictures of a running game, for its save snapshots.
enum GameScreenshot {
    /// JPEG data of `image`, scaled down to at most `maxWidth` pixels across.
    static func jpeg(from image: UIImage, maxWidth: CGFloat = 480) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxWidth / size.width)
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.8) { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
