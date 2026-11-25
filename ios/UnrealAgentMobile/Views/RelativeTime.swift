//
//  RelativeTime.swift
//  UnrealAgentMobile
//

import Foundation

/// 一覧に出す相対時刻の文言（仕様書 6章）。
enum RelativeTime {
    /// 例: 「3分前」。1分に満たなければ「たった今」。
    static func text(for date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 {
            return "たった今"
        }
        let minutes = Int(seconds / 60)
        if minutes < 60 {
            return "\(minutes)分前"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours)時間前"
        }
        let days = hours / 24
        if days < 30 {
            return "\(days)日前"
        }
        if days < 365 {
            return "\(days / 30)か月前"
        }
        return "\(days / 365)年前"
    }
}
