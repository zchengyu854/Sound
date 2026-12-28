import AppKit
import SwiftUI
import Testing
@testable import BreezeVoice

@Test func personaAvatarMonogramAndDeterministicPalette() {
    #expect(PersonaAvatar.monogram(for: "小张") == "小")
    #expect(PersonaAvatar.monogram(for: "  alice  ") == "A")
    #expect(PersonaAvatar.monogram(for: "") == "声")
    #expect(PersonaAvatar.monogram(for: "   \n ") == "声")

    let idx1 = PersonaAvatar.paletteIndex(for: "小张")
    let idx2 = PersonaAvatar.paletteIndex(for: "小张")
    #expect(idx1 == idx2)
    #expect(idx1 >= 0 && idx1 < PersonaAvatar.paletteCount)
}

@Test func compactAudioPillDurationFormatting() {
    #expect(CompactAudioPill.formatDuration(nil) == nil)
    #expect(CompactAudioPill.formatDuration(0) == nil)
    #expect(CompactAudioPill.formatDuration(-3.2) == nil)
    #expect(CompactAudioPill.formatDuration(.nan) == nil)
    #expect(CompactAudioPill.formatDuration(.infinity) == nil)
    #expect(CompactAudioPill.formatDuration(8.74) == "8.7s")
    #expect(CompactAudioPill.formatDuration(59.9) == "59.9s")
    #expect(CompactAudioPill.formatDuration(60) == "1:00")
    #expect(CompactAudioPill.formatDuration(125.4) == "2:05")
}

@Test func breezePaletteAdaptsBetweenLightAndDarkAppearances() {
    let lightAppearance = NSAppearance(named: .aqua)!
    let darkAppearance = NSAppearance(named: .darkAqua)!

    let lightCanvas = BreezePalette.resolvedHex(for: .canvas, appearance: lightAppearance)
    let darkCanvas = BreezePalette.resolvedHex(for: .canvas, appearance: darkAppearance)
    let lightSurface = BreezePalette.resolvedHex(for: .surface, appearance: lightAppearance)
    let darkSurface = BreezePalette.resolvedHex(for: .surface, appearance: darkAppearance)

    #expect(lightCanvas != darkCanvas)
    #expect(lightSurface != darkSurface)
    #expect(lightCanvas == 0xF6F6F5)
    #expect(darkCanvas == 0x161618)
    #expect(lightSurface == 0xFFFFFF)
    #expect(darkSurface == 0x202024)
}

@Test func chatHistorySearchFiltersByTopicAndTargetName() {
    let conv1 = Conversation(
        id: "c1", voiceId: "v1", voiceName: "默认女声",
        characterId: "ch1", characterSnapshot: nil, characterRevisionId: nil,
        title: "小辣椒鸡蛋", createdAt: nil, updatedAt: nil
    )
    let conv2 = Conversation(
        id: "c2", voiceId: "v2", voiceName: "低沉男声",
        characterId: nil, characterSnapshot: nil, characterRevisionId: nil,
        title: "Weekend Plan", createdAt: nil, updatedAt: nil
    )
    let displayNames: [String: String] = ["c1": "小张", "c2": "低沉男声"]
    let displayTitle: (Conversation) -> String = { displayNames[$0.id] ?? "" }

    // Empty / whitespace query returns full list in original order
    #expect(ChatHistoryLogic.filterConversations([conv1, conv2], query: "   ", displayTitle: displayTitle).map(\.id) == ["c1", "c2"])

    // Matches topic title case-insensitively
    #expect(ChatHistoryLogic.filterConversations([conv1, conv2], query: "weekend", displayTitle: displayTitle).map(\.id) == ["c2"])

    // Matches character/voice display name
    #expect(ChatHistoryLogic.filterConversations([conv1, conv2], query: "小张", displayTitle: displayTitle).map(\.id) == ["c1"])

    // Unmatched query returns empty
    #expect(ChatHistoryLogic.filterConversations([conv1, conv2], query: "不存在", displayTitle: displayTitle).isEmpty)
}

@Test func chatHistoryCompactTimestampFormatsIsoAndSqliteDates() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)! // Asia/Shanghai
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 14, minute: 30))!

    // Same day (ISO with fractional seconds UTC 06:15Z -> 14:15 +08:00)
    #expect(ChatHistoryLogic.compactTimestamp("2026-12-25T06:15:10.123Z", now: now, calendar: calendar) == "14:15")

    // Yesterday (SQLite UTC string 2026-12-24 10:00:00 -> 18:00 +08:00)
    #expect(ChatHistoryLogic.compactTimestamp("2026-12-24 10:00:00", now: now, calendar: calendar) == "昨天")

    // Earlier this year (standard ISO)
    #expect(ChatHistoryLogic.compactTimestamp("2026-08-03T02:00:00Z", now: now, calendar: calendar) == "8/3")

    // Previous year
    #expect(ChatHistoryLogic.compactTimestamp("2025-11-09 04:00:00", now: now, calendar: calendar) == "25/11/9")

    // Invalid / empty
    #expect(ChatHistoryLogic.compactTimestamp(nil, now: now, calendar: calendar) == nil)
    #expect(ChatHistoryLogic.compactTimestamp("", now: now, calendar: calendar) == nil)
    #expect(ChatHistoryLogic.compactTimestamp("not-a-date", now: now, calendar: calendar) == nil)
}

@Test func chatHistoryDraftValidation() {
    #expect(!ChatHistoryLogic.canSendDraft("", isSending: false))
    #expect(!ChatHistoryLogic.canSendDraft("   \n\t ", isSending: false))
    #expect(!ChatHistoryLogic.canSendDraft("你好", isSending: true))
    #expect(ChatHistoryLogic.canSendDraft("你好", isSending: false))
}

@Test func mainWindowBackendStatusEvaluationCoversAllStates() {
    #expect(MainWindowLogic.compactLabel(for: .conversations) == "对话")
    #expect(MainWindowLogic.compactLabel(for: .characters) == "人物")
    #expect(MainWindowLogic.compactLabel(for: .voices) == "声音")
    #expect(MainWindowLogic.compactLabel(for: .settings) == "设置")

    // No health yet
    let starting = MainWindowLogic.evaluateBackend(health: nil, backendState: .starting)
    #expect(starting.level == .loading)

    let failed = MainWindowLogic.evaluateBackend(health: nil, backendState: .failed("端口被占用"))
    #expect(failed.level == .error)
    #expect(failed.text == "启动失败：端口被占用")

    // Health error / loading / missing LLM / busy / ready
    let modelLoading = HealthStatus(
        startupId: nil, modelStatus: "loading", modelError: nil, busy: false,
        llmConfigured: true, sttStatus: "ready", sttError: nil,
        activeKind: nil, acceptingTasks: true, serviceError: nil
    )
    #expect(MainWindowLogic.evaluateBackend(health: modelLoading, backendState: .running(managed: true)).level == .loading)

    let modelFailed = HealthStatus(
        startupId: nil, modelStatus: "failed", modelError: "oom", busy: false,
        llmConfigured: true, sttStatus: "ready", sttError: nil,
        activeKind: nil, acceptingTasks: true, serviceError: nil
    )
    #expect(MainWindowLogic.evaluateBackend(health: modelFailed, backendState: .running(managed: true)).level == .error)

    let notAccepting = HealthStatus(
        startupId: nil, modelStatus: "ready", modelError: nil, busy: false,
        llmConfigured: true, sttStatus: "ready", sttError: nil,
        activeKind: nil, acceptingTasks: false, serviceError: nil
    )
    let notAcceptingRes = MainWindowLogic.evaluateBackend(health: notAccepting, backendState: .running(managed: true))
    #expect(notAcceptingRes.level == .error)
    #expect(notAcceptingRes.text == "引擎已停止接收任务")

    let needLLM = HealthStatus(
        startupId: nil, modelStatus: "ready", modelError: nil, busy: false,
        llmConfigured: false, sttStatus: "ready", sttError: nil,
        activeKind: nil, acceptingTasks: true, serviceError: nil
    )
    let needLLMRes = MainWindowLogic.evaluateBackend(health: needLLM, backendState: .running(managed: true))
    #expect(needLLMRes.level == .healthy)
    #expect(needLLMRes.text == "待配置大模型")

    let readyBusy = HealthStatus(
        startupId: nil, modelStatus: "ready", modelError: nil, busy: true,
        llmConfigured: true, sttStatus: "ready", sttError: nil,
        activeKind: nil, acceptingTasks: true, serviceError: nil
    )
    #expect(MainWindowLogic.evaluateBackend(health: readyBusy, backendState: .running(managed: true)).text == "本地引擎合成中…")

    let readyIdle = HealthStatus(
        startupId: nil, modelStatus: "ready", modelError: nil, busy: false,
        llmConfigured: true, sttStatus: "ready", sttError: nil,
        activeKind: nil, acceptingTasks: true, serviceError: nil
    )
    let readyRes = MainWindowLogic.evaluateBackend(health: readyIdle, backendState: .running(managed: true))
    #expect(readyRes.level == .healthy)
    #expect(readyRes.text == "本地引擎已就绪")
}
