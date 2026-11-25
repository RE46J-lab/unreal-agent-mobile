//
//  ActivityShareView.swift
//  UnrealAgentMobile
//

import SwiftUI
import UIKit

/// iOS の共有画面（仕様書 12.4）。
///
/// 題は `subject`、本文は共有する中身として渡す。
struct ActivityShareView: UIViewControllerRepresentable {
    let title: String
    let text: String
    /// 共有の画面を閉じたとき。
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: [ShareItemSource(title: title, text: text)],
            applicationActivities: nil
        )
        controller.completionWithItemsHandler = { _, _, _, _ in
            onFinish()
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// 共有する本文と題（12.4）。題は `subject` として渡す。
private final class ShareItemSource: NSObject, UIActivityItemSource {
    private let title: String
    private let text: String

    init(title: String, text: String) {
        self.title = title
        self.text = text
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        text
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        text
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        title
    }
}
