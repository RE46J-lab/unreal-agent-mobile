//
//  NoticeBannerView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// チャット画面の上部の通知の帯（仕様書 12.1）。
///
/// `level` で色を変える。`retry` が真なら「/retry で送り直す」を出す。
struct NoticeBannerView: View {
    let notice: ChatSession.Notice
    let onDismiss: () -> Void
    let onRetry: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.caption2)
            Text(notice.text)
                .font(.caption)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if notice.retry {
                Button("/retry で送り直す", action: onRetry)
                    .font(.caption)
                    .buttonStyle(.bordered)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .padding(2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("閉じる")
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var color: Color {
        switch notice.level {
        case .info:
            return .accentColor
        case .warning:
            return .orange
        case .error:
            return .red
        }
    }

    private var symbol: String {
        switch notice.level {
        case .info:
            return "info.circle.fill"
        case .warning:
            return "exclamationmark.triangle.fill"
        case .error:
            return "xmark.octagon.fill"
        }
    }
}
