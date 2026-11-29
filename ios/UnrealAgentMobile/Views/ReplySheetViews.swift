//
//  ReplySheetViews.swift
//  UnrealAgentMobile
//

import SwiftUI

/// 下から出すシート（仕様書 12.2）。
///
/// 題と本文。本文は等幅で、折り返さず、縦横にスクロールする。
struct ReplySheetView: View {
    let sheet: SheetReply
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                if !sheet.title.isEmpty {
                    Text(sheet.title)
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Button("閉じる", action: onClose)
                    .font(.callout)
            }
            ScrollView([.horizontal, .vertical]) {
                Text(sheet.text)
                    .font(.system(.body, design: .monospaced))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: true, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(16)
    }
}

/// 下から出すピッカー（仕様書 12.3）。
///
/// 題、補足、`detail`、選択肢を出す。`selection` に印を付ける。選択肢が空なら補足だけを出す。
struct PickerSheetView: View {
    let picker: PickerReply
    /// `pick` の応答を待っている。選択肢は押せない（12.3）。
    let isPicking: Bool
    let onSelect: (Int) -> Void
    let onBack: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                if picker.back {
                    Button("戻る", action: onBack)
                        .font(.callout)
                        .disabled(isPicking)
                }
                Spacer(minLength: 8)
                Button("閉じる", action: onClose)
                    .font(.callout)
            }
            if !picker.title.isEmpty {
                Text(picker.title)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
            }
            if let hint = picker.hint, !hint.isEmpty {
                Text(hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            if let detail = picker.detail, !detail.isEmpty {
                Text(detail)
                    .font(.callout)
                    .multilineTextAlignment(.leading)
            }
            if !picker.options.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(picker.options.enumerated()), id: \.offset) { index, option in
                            Button {
                                onSelect(index)
                            } label: {
                                row(option, isSelected: index == picker.selection)
                            }
                            .buttonStyle(.plain)
                            .disabled(isPicking)
                            Divider()
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ option: String, isSelected: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.callout)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            Text(option)
                .font(.callout)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}
