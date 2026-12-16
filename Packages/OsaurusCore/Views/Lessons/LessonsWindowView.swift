//
//  LessonsWindowView.swift
//  osaurus
//
//  The Lessons window's pages: the overview (progress, what to do next,
//  the plan or every lesson, what you've done), a lesson one step at a time
//  with its checklist, the interview, the plan it makes, and a finished
//  lesson. Every page is a title, one short line, then its content, with at
//  most one primary button.
//
//  Intel port of upstream #3650 / #3668 / #3671 (`LessonsWindowView`).
//  Upstream draws with its Home design system (`SettingsButton`,
//  `WorkflowRowList`, `settingsChrome`, `theme.space`); Intel has none of
//  it, so the same pages are drawn with the Intel theme, `ThemedBorderedButtonStyle`
//  and `ThemedSegmentedPicker`. Not ported: Report an Issue (Intel has no
//  in-app report form) and the finished page's confetti burst. No
//  animation runs on its own.
//

import SwiftUI

struct LessonsWindowView: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    @ObservedObject private var coach = LessonCoach.shared

    var body: some View {
        VStack(spacing: 0) {
            LessonsHeader(runner: runner)
                .frame(height: LessonsHeader.height)
            Rectangle()
                .fill(theme.primaryBorder.opacity(0.5))
                .frame(height: 1)
            page
                .id(pageKey)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(theme.primaryBackground)
        .animation(theme.animationMedium(), value: runner.page)
        .onAppear { runner.refresh() }
    }

    private var pageKey: String {
        switch runner.page {
        case .overview: return "overview"
        case .lesson(let id): return "lesson.\(id)"
        case .interview(let index): return "interview.\(index)"
        case .plan: return "plan"
        case .finished(let id): return "finished.\(id)"
        }
    }

    @ViewBuilder
    private var page: some View {
        switch runner.page {
        case .overview:
            LessonsOverviewPage(runner: runner)
        case .lesson(let id):
            if let lesson = runner.catalog.lesson(id) {
                LessonsStepPage(runner: runner, lesson: lesson, targetVisible: coach.isTargetVisible)
            } else {
                LessonsOverviewPage(runner: runner)
            }
        case .interview(let index):
            LessonsInterviewPage(runner: runner, index: index)
        case .plan:
            LessonsPlanPage(runner: runner)
        case .finished(let id):
            LessonsFinishedPage(runner: runner, lessonId: id)
        }
    }
}

// MARK: - Building blocks

/// A button in the window's footer and cards.
private struct LessonButton: View {
    enum Kind { case primary, secondary, tertiary }

    let kind: Kind
    let title: String
    var icon: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(verbatim: title)
                if let icon {
                    Image(systemName: icon).font(.system(size: 10, weight: .medium))
                }
            }
            .fixedSize()
        }
        .buttonStyle(style)
        .controlSize(.small)
    }

    private var style: ThemedBorderedButtonStyle {
        switch kind {
        case .primary: return ThemedBorderedButtonStyle(prominent: true)
        case .secondary, .tertiary: return ThemedBorderedButtonStyle()
        }
    }
}

private struct LessonCardModifier: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.cardBorder, lineWidth: 1))
            )
    }
}

extension View {
    fileprivate func lessonCard() -> some View { modifier(LessonCardModifier()) }
}

/// Rows in one card, with a hairline between them.
private struct LessonRowList<Item: Identifiable, Row: View>: View {
    @Environment(\.theme) private var theme
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle().fill(theme.primaryBorder.opacity(0.4)).frame(height: 1)
                }
                row(item)
            }
        }
        .lessonCard()
    }
}

/// A section's title with a small caption beside it.
private struct LessonSectionHeader: View {
    @Environment(\.theme) private var theme
    let title: String
    var caption: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: title)
                .font(theme.font(size: 12, weight: .semibold))
                .foregroundColor(theme.secondaryText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let caption {
                Text(verbatim: caption)
                    .font(theme.font(size: 11))
                    .foregroundColor(theme.tertiaryText)
            }
        }
    }
}

private struct LessonProgressBar: View {
    @Environment(\.theme) private var theme
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.primaryBorder.opacity(0.5))
                Capsule()
                    .fill(theme.accentColor)
                    .frame(width: proxy.size.width * CGFloat(max(0, min(1, value))))
            }
        }
        .frame(height: 4)
    }
}

/// Lesson copy with `**On-Screen Labels**` set in bold.
struct LessonRichText: View {
    let text: String

    var body: some View {
        Text(LessonText.attributed(text))
    }
}

/// Lessons finished, as a ring.
struct LessonProgressRing: View {
    @Environment(\.theme) private var theme
    let fraction: Double
    var size: CGFloat = 18
    var lineWidth: CGFloat = 2

    var body: some View {
        ZStack {
            Circle().stroke(theme.primaryBorder.opacity(0.6), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(theme.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A lesson's or milestone's symbol, quiet.
private struct LessonGlyph: View {
    @Environment(\.theme) private var theme
    let icon: String
    var done = false

    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : icon)
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(done ? theme.successColor : theme.secondaryText)
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
    }
}

/// A small chip: a count or a state.
private struct LessonChip: View {
    @Environment(\.theme) private var theme
    let title: String
    var tint: Color?

    var body: some View {
        Text(verbatim: title)
            .font(theme.font(size: 11, weight: .medium))
            .foregroundColor(tint ?? theme.secondaryText)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill((tint ?? theme.secondaryText).opacity(0.12)))
            .fixedSize()
    }
}

/// Hover wash, hand cursor and button semantics for a tappable row.
private struct LessonRowInteraction: ViewModifier {
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(isHovered ? theme.secondaryBackground.opacity(0.6) : Color.clear)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { isHovered = $0 }
            .pointingHandCursor()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

// MARK: - Scaffold

/// The bar under the title bar: Back on every page but the overview, and
/// the overflow menu: restart, redo the plan and reset once there is
/// something to redo.
private struct LessonsHeader: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    @State private var confirmsReset = false
    @State private var confirmsRedo = false

    static let height: CGFloat = 38

    var body: some View {
        HStack(spacing: 6) {
            if runner.page != .overview {
                Button {
                    withAnimation(theme.animationQuick()) { runner.showOverview() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text(localized: "Back to Lessons").font(theme.font(size: 12, weight: .medium))
                    }
                    .foregroundColor(theme.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("[", modifiers: .command)
                .pointingHandCursor()
                .transition(.opacity)
            }
            Spacer(minLength: 0)
            if hasMenuItems {
                Menu {
                    menu
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                        .foregroundColor(theme.secondaryText)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .themedMenu()
                .fixedSize()
                .localizedHelp("More actions")
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .themedAlert(
            L("Reset All Lessons"),
            isPresented: $confirmsReset,
            message: L("Your lesson progress, interview answers and plan are cleared. What you've done stays."),
            primaryButton: .destructive(L("Reset"), action: { runner.resetAll() }),
            secondaryButton: .cancel(L("Cancel")))
        .themedAlert(
            L("Redo Learning Plan"),
            isPresented: $confirmsRedo,
            message: L("Start from your earlier answers, or answer the questions fresh?"),
            buttons: [
                .primary(L("Use My Answers")) { runner.openInterview(keepingAnswers: true) },
                .primary(L("Start Fresh")) { runner.openInterview(keepingAnswers: false) },
                .cancel(L("Cancel")),
            ])
    }

    private var openLessonId: String? {
        switch runner.page {
        case .lesson(let id), .finished(let id): return id
        default: return nil
        }
    }

    private var hasProgress: Bool {
        runner.completedCount > 0 || runner.activeLesson != nil || runner.progress.interviewCompletedAt != nil
    }

    private var hasMenuItems: Bool {
        openLessonId != nil || hasProgress
    }

    @ViewBuilder
    private var menu: some View {
        if let id = openLessonId {
            Button {
                runner.restartLesson(id)
            } label: {
                Label(localized: "Restart This Lesson", systemImage: "arrow.counterclockwise")
            }
        }
        if runner.progress.interviewCompletedAt != nil {
            Button {
                confirmsRedo = true
            } label: {
                Label(localized: "Redo Learning Plan…", systemImage: "list.bullet.clipboard")
            }
        }
        if hasProgress {
            Button(role: .destructive) {
                confirmsReset = true
            } label: {
                Label(localized: "Reset All Lessons…", systemImage: "arrow.uturn.backward.circle")
            }
        }
    }
}

/// A page: the scrolling content, then the page's buttons on a bar that
/// stays put.
private struct LessonsPage<Content: View, Footer: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    content
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if Footer.self != EmptyView.self {
                Rectangle().fill(theme.primaryBorder.opacity(0.5)).frame(height: 1)
                HStack(spacing: 8) { footer }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

extension LessonsPage where Footer == EmptyView {
    fileprivate init(@ViewBuilder content: () -> Content) {
        self.content = content()
        self.footer = EmptyView()
    }
}

/// A page's title and its one line. Both already localized.
private struct LessonsPageTitle: View {
    @Environment(\.theme) private var theme
    let title: String
    var line: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .font(theme.font(size: 20, weight: .semibold))
                .foregroundColor(theme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let line {
                Text(verbatim: line)
                    .font(theme.font(size: 13))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct LessonRow: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    let lesson: Lesson
    let source: LessonOpenSource

    var body: some View {
        let done = runner.progress.isCompleted(lesson.id)
        let steps = runner.progress.doneCount(of: lesson)
        let inProgress = runner.activeLesson?.id == lesson.id
        HStack(alignment: .center, spacing: 12) {
            LessonGlyph(icon: lesson.icon, done: done)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: lesson.title)
                    .font(theme.font(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                Text(verbatim: lesson.summary)
                    .font(theme.font(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !done, inProgress || steps > 0 {
                LessonChip(title: L("\(steps) of \(lesson.steps.count) steps"))
            } else if !done {
                Text(verbatim: L("\(lesson.minutes) min"))
                    .font(theme.font(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize()
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(theme.tertiaryText)
                .accessibilityHidden(true)
        }
        .modifier(LessonRowInteraction { runner.open(lesson: lesson.id, source: source) })
        .accessibilityValue(done ? Text(localized: "Done") : Text(verbatim: ""))
    }
}

// MARK: - Overview

private struct LessonsOverviewPage: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    @State private var list: LessonList = .plan

    /// With a plan, the lessons show one list at a time: the plan, or every
    /// lesson by group.
    enum LessonList: Hashable { case plan, all }

    var body: some View {
        LessonsPage {
            Text(localized: "Short, hands-on lessons that show you around Osaurus.")
                .font(theme.font(size: 13))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            LessonsProgressHero(runner: runner)
            if let lesson = runner.activeLesson ?? runner.nextLesson {
                LessonsNextCard(runner: runner, lesson: lesson, isContinuing: runner.activeLesson != nil)
            }
            if runner.progress.interviewCompletedAt == nil {
                LessonsInterviewInvite(runner: runner)
            }
            let plan = runner.plan
            if plan.isEmpty {
                groups
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    ThemedSegmentedPicker(
                        selection: $list,
                        options: [(.plan, L("Your Plan")), (.all, L("All Lessons"))])
                    switch list {
                    case .plan:
                        VStack(alignment: .leading, spacing: 8) {
                            LessonSectionHeader(title: L("Your Plan"), caption: caption(for: plan))
                            LessonRowList(items: plan) { lesson in
                                LessonRow(runner: runner, lesson: lesson, source: .plan)
                            }
                        }
                    case .all:
                        groups
                    }
                }
            }
            LessonsAccomplishments(runner: runner)
        }
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(runner.catalog.index.groups) { group in
                let lessons = group.lessons.compactMap(runner.catalog.lesson)
                VStack(alignment: .leading, spacing: 8) {
                    LessonSectionHeader(title: group.title, caption: caption(for: lessons))
                    LessonRowList(items: lessons) { lesson in
                        LessonRow(runner: runner, lesson: lesson, source: .index)
                    }
                }
            }
        }
    }

    private func caption(for lessons: [Lesson]) -> String {
        let done = lessons.filter { runner.progress.isCompleted($0.id) }.count
        return L("\(done) of \(lessons.count) done")
    }
}

/// How far along the person is, and a word about it.
private struct LessonsProgressHero: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                LessonProgressRing(fraction: runner.fractionComplete, size: 52, lineWidth: 4)
                Text(verbatim: "\(runner.completedCount)")
                    .font(theme.font(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundColor(theme.primaryText)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L("\(runner.completedCount) of \(runner.totalCount) lessons done"))
                    .font(theme.font(size: 14, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(verbatim: encouragement)
                    .font(theme.font(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .lessonCard()
        .accessibilityElement(children: .combine)
    }

    private var encouragement: String {
        let done = runner.completedCount, total = runner.totalCount
        if total > 0, done == total { return L("You've finished every lesson. Well done.") }
        if done * 2 >= total, done > 0 { return L("You're over halfway. Keep going.") }
        if done > 0 { return L("Good start. Each lesson takes a few minutes.") }
        if runner.activeLesson != nil { return L("You're on your way. Pick up where you left off.") }
        return L("Each one takes a few minutes. Start whenever you like.")
    }
}

/// The lesson in progress, else the next one to take, with the page's
/// one primary button.
private struct LessonsNextCard: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    let lesson: Lesson
    let isContinuing: Bool

    var body: some View {
        let done = runner.progress.doneCount(of: lesson)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                LessonGlyph(icon: lesson.icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: isContinuing ? L("Continue") : L("Up Next"))
                        .font(theme.font(size: 11))
                        .foregroundColor(theme.tertiaryText)
                    Text(verbatim: lesson.title)
                        .font(theme.font(size: 14, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: detail(done: done))
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isContinuing {
                LessonProgressBar(value: Double(done) / Double(max(lesson.steps.count, 1)))
                    .accessibilityHidden(true)
            }
            LessonButton(kind: .primary, title: isContinuing ? L("Continue Lesson") : L("Start Lesson")) {
                runner.open(lesson: lesson.id, source: runner.progress.plan.contains(lesson.id) ? .plan : .index)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lessonCard()
    }

    private func detail(done: Int) -> String {
        if isContinuing {
            let step = runner.progress.currentStep(of: lesson)?.title
            let position = L("Step \(min(done + 1, lesson.steps.count)) of \(lesson.steps.count)")
            return step.map { "\(position): \($0)" } ?? position
        }
        return lesson.summary
    }
}

private struct LessonsInterviewInvite: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LessonGlyph(icon: "list.bullet.clipboard")
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized: "Not sure where to begin?")
                        .font(theme.font(size: 13, weight: .medium))
                        .foregroundColor(theme.primaryText)
                    Text(localized: "Answer two quick questions and we'll suggest lessons for you.")
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LessonButton(kind: .secondary, title: L("Help Me Choose")) { runner.openInterview() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .lessonCard()
    }
}

/// Milestones the person has reached, newest first.
private struct LessonsAccomplishments: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner

    private struct Item: Identifiable {
        let milestone: LessonMilestone
        var id: String { milestone.id }
    }

    var body: some View {
        let reached = runner.reachedMilestones
        if !reached.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                LessonSectionHeader(title: L("What You've Done"), caption: "\(reached.count)")
                LessonRowList(items: reached.map { Item(milestone: $0.milestone) }) { item in
                    HStack(spacing: 12) {
                        LessonGlyph(icon: item.milestone.icon)
                        Text(verbatim: item.milestone.title)
                            .font(theme.font(size: 13, weight: .medium))
                            .foregroundColor(theme.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(theme.successColor)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(Text(localized: "Done"))
                }
            }
        }
    }
}

// MARK: - Lesson

private struct LessonsStepPage: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    let lesson: Lesson
    let targetVisible: Bool

    var body: some View {
        let done = runner.progress.doneCount(of: lesson)
        let step = runner.activeLesson?.id == lesson.id ? runner.currentStep : nil
        LessonsPage {
            VStack(alignment: .leading, spacing: 8) {
                LessonsPageTitle(title: lesson.title)
                HStack(spacing: 8) {
                    Text(verbatim: L("Step \(min(done + 1, lesson.steps.count)) of \(lesson.steps.count)"))
                        .font(theme.font(size: 11).monospacedDigit())
                        .foregroundColor(theme.secondaryText)
                        .fixedSize()
                    LessonProgressBar(value: Double(done) / Double(max(lesson.steps.count, 1)))
                }
                .accessibilityElement(children: .combine)
            }
            if let finished = runner.justFinishedStep {
                LessonsStepDoneLine(step: finished)
                    .id(finished.id)
                    .transition(.opacity)
            }
            if let step {
                LessonsStepCard(runner: runner, step: step, targetVisible: targetVisible)
                    .id(step.id)
                    .transition(.opacity)
            }
            LessonsStepChecklist(runner: runner, lesson: lesson, current: step?.id)
        } footer: {
            if let step {
                footer(step, isLast: done + 1 >= lesson.steps.count)
            } else {
                Spacer(minLength: 0)
                LessonButton(kind: .primary, title: L("Continue Lesson")) {
                    runner.open(lesson: lesson.id, source: .index)
                }
            }
        }
        .animation(theme.animationMedium(), value: step?.id)
    }

    @ViewBuilder
    private func footer(_ step: LessonStep, isLast: Bool) -> some View {
        let manual = !runner.checksItself(step)
        let canShow = step.go != nil || step.highlight != nil
        if runner.canGoBack {
            LessonButton(kind: .secondary, title: L("Back")) { runner.previousStep() }
                .localizedHelp("Goes back to the step before")
        }
        if !manual {
            LessonButton(kind: .tertiary, title: L("Skip")) { runner.skipStep() }
                .localizedHelp("Moves on to the next step")
        }
        Spacer(minLength: 0)
        if canShow {
            LessonButton(kind: !manual && !targetVisible ? .primary : .secondary, title: L("Show Me")) {
                runner.showMe()
            }
        }
        if manual {
            LessonButton(kind: .primary, title: step.button ?? (isLast ? L("Done") : L("Next"))) {
                runner.completeStep()
            }
        }
    }
}

/// The current step: what to do and why, any notes, and how it finishes.
private struct LessonsStepCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @ObservedObject var runner: LessonRunner
    let step: LessonStep
    let targetVisible: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: step.title)
                    .font(theme.font(size: 14, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                LessonRichText(text: step.body)
                    .font(theme.font(size: 13))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(runner.notes(for: step).enumerated()), id: \.offset) { _, note in
                LessonNoteView(runner: runner, note: note)
            }
            if case .permission(let permission)? = step.control {
                LessonPermissionControl(permission: permission)
            }
            if let link = step.learnMore {
                LessonButton(kind: .tertiary, title: link.title, icon: "arrow.up.right.square") {
                    openURL(link.url)
                }
                .help(link.url.host ?? link.url.absoluteString)
            }
            if let hint {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: hint.icon)
                        .font(.system(size: 10))
                        .foregroundColor(theme.tertiaryText)
                        .accessibilityHidden(true)
                    LessonRichText(text: hint.text)
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lessonCard()
    }

    private var hint: (icon: String, text: String)? {
        if step.highlight != nil, !targetVisible {
            return ("eye", L("Click **Show Me** to find it."))
        }
        if runner.checksItself(step) {
            return ("checkmark.circle", L("This step checks itself off once you've done it."))
        }
        return nil
    }
}

/// The step just finished, checked off.
private struct LessonsStepDoneLine: View {
    @Environment(\.theme) private var theme
    let step: LessonStep

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundColor(theme.successColor)
                .accessibilityHidden(true)
            Text(verbatim: L("Nice. “\(step.title)” is done."))
                .font(theme.font(size: 12))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Every step of the lesson: done, current, still to come.
private struct LessonsStepChecklist: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    let lesson: Lesson
    let current: String?

    var body: some View {
        let done = runner.progress.record(lesson.id).doneSteps
        VStack(alignment: .leading, spacing: 8) {
            LessonSectionHeader(title: L("Steps"))
            LessonRowList(items: lesson.steps) { step in
                let state: StepState = done.contains(step.id) ? .done : step.id == current ? .current : .upcoming
                HStack(spacing: 10) {
                    marker(state)
                    Text(verbatim: step.title)
                        .font(theme.font(size: 12, weight: state == .current ? .medium : .regular))
                        .foregroundColor(color(state))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                .accessibilityValue(Text(localized: state.label))
            }
        }
    }

    private enum StepState {
        case done, current, upcoming

        var label: LocalizedStringKey {
            switch self {
            case .done: return "Done"
            case .current: return "Current step"
            case .upcoming: return "Not started"
            }
        }
    }

    private func color(_ state: StepState) -> Color {
        switch state {
        case .done: return theme.secondaryText
        case .current: return theme.primaryText
        case .upcoming: return theme.tertiaryText
        }
    }

    @ViewBuilder
    private func marker(_ state: StepState) -> some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(theme.successColor)
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(theme.primaryBackground)
            case .current:
                Circle().strokeBorder(theme.primaryText, lineWidth: 1.5)
                Circle().fill(theme.primaryText).padding(4)
            case .upcoming:
                Circle().strokeBorder(theme.primaryBorder, lineWidth: 1.5)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

private struct LessonNoteView: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    let note: LessonNote

    var body: some View {
        let tint = note.tone == .warning ? theme.warningColor : theme.infoColor
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: note.tone == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .font(.system(size: 10))
                    .foregroundColor(tint)
                    .accessibilityHidden(true)
                LessonRichText(text: note.text)
                    .font(theme.font(size: 12))
                    .foregroundColor(theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let choice = note.offer, let name = runner.modelName(choice) {
                LessonButton(kind: .secondary, title: L("Switch to \(name)")) {
                    runner.selectModel(choice)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.1)))
    }
}

/// A permission a step asks for: what it is, whether it's allowed, and
/// the button that brings up macOS's prompt.
private struct LessonPermissionControl: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var service = SystemPermissionService.shared
    let permission: SystemPermission

    var body: some View {
        let granted = service.permissionStates[permission] ?? false
        HStack(spacing: 10) {
            Image(systemName: permission.systemIconName)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(theme.secondaryText)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: permission.displayName)
                    .font(theme.font(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)
                LessonChip(
                    title: granted ? L("Allowed") : L("Not allowed yet"),
                    tint: granted ? theme.successColor : nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if granted {
                LessonButton(kind: .tertiary, title: L("Open System Settings")) {
                    service.openSystemSettings(for: permission)
                }
            } else {
                LessonButton(kind: .secondary, title: L("Allow")) {
                    service.requestPermission(permission)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.secondaryBackground.opacity(0.6)))
    }
}

// MARK: - Interview

private struct LessonsInterviewPage: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    let index: Int

    var body: some View {
        let questions = runner.catalog.interview.questions
        if questions.indices.contains(index) {
            let question = questions[index]
            let answered = !(runner.progress.answers[question.id] ?? []).isEmpty
            LessonsPage {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text(verbatim: L("Question \(index + 1) of \(questions.count)"))
                            .font(theme.font(size: 11).monospacedDigit())
                            .foregroundColor(theme.secondaryText)
                            .fixedSize()
                        LessonProgressBar(value: Double(index + 1) / Double(max(questions.count, 1)))
                    }
                    .accessibilityElement(children: .combine)
                    LessonsPageTitle(
                        title: question.title,
                        line: question.detail ?? (question.multiple ? L("Pick as many as you like.") : nil))
                }
                LessonRowList(items: question.options) { option in
                    LessonsOptionRow(
                        option: option, multiple: question.multiple, chosen: runner.isChosen(option, in: question)
                    ) {
                        runner.choose(option, in: question)
                    }
                }
            } footer: {
                if index > 0 {
                    LessonButton(kind: .secondary, title: L("Back")) { runner.previousQuestion() }
                }
                Spacer(minLength: 0)
                if !answered {
                    LessonButton(kind: .tertiary, title: L("Skip")) { runner.nextQuestion() }
                }
                LessonButton(
                    kind: .primary, title: index + 1 == questions.count ? L("See My Plan") : L("Next")
                ) {
                    runner.nextQuestion()
                }
                .disabled(!answered)
            }
        }
    }
}

private struct LessonsOptionRow: View {
    @Environment(\.theme) private var theme
    let option: LessonOption
    let multiple: Bool
    let chosen: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(chosen ? theme.accentColor : theme.tertiaryText)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(verbatim: option.title)
                .font(theme.font(size: 13, weight: .medium))
                .foregroundColor(theme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(LessonRowInteraction(action: onToggle))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var symbol: String {
        switch (multiple, chosen) {
        case (true, true): return "checkmark.square.fill"
        case (true, false): return "square"
        case (false, true): return "largecircle.fill.circle"
        case (false, false): return "circle"
        }
    }
}

// MARK: - Plan

private struct LessonsPlanPage: View {
    @ObservedObject var runner: LessonRunner

    var body: some View {
        LessonsPage {
            LessonsPageTitle(
                title: L("Your Plan"),
                line: L("Picked from your answers. Start with the first, or choose any."))
            LessonRowList(items: runner.plan) { lesson in LessonRow(runner: runner, lesson: lesson, source: .plan) }
        } footer: {
            LessonButton(kind: .secondary, title: L("All Lessons")) { runner.showOverview() }
            Spacer(minLength: 0)
            if let first = runner.nextLesson {
                LessonButton(kind: .primary, title: L("Start First Lesson")) {
                    runner.open(lesson: first.id, source: .plan)
                }
                .help(first.title)
            }
        }
    }
}

// MARK: - Finished

private struct LessonsFinishedPage: View {
    @Environment(\.theme) private var theme
    @ObservedObject var runner: LessonRunner
    let lessonId: String

    var body: some View {
        let lesson = runner.catalog.lesson(lessonId)
        LessonsPage {
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundColor(theme.successColor)
                    .accessibilityHidden(true)
                    .frame(maxWidth: .infinity)
                VStack(spacing: 4) {
                    Text(verbatim: lesson?.accomplishment ?? L("Lesson complete"))
                        .font(theme.font(size: 20, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let lesson {
                        Text(verbatim: L("You finished “\(lesson.title)”."))
                            .font(theme.font(size: 13))
                            .foregroundColor(theme.secondaryText)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
            progress
            if let lesson {
                VStack(alignment: .leading, spacing: 8) {
                    LessonSectionHeader(title: L("What You Did"))
                    LessonRowList(items: lesson.steps) { step in
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(theme.successColor)
                                .accessibilityHidden(true)
                            Text(verbatim: step.title)
                                .font(theme.font(size: 12))
                                .foregroundColor(theme.primaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
            }
        } footer: {
            LessonButton(kind: .secondary, title: L("Back to Lessons")) { runner.showOverview() }
            Spacer(minLength: 0)
            if let next = runner.nextLesson, next.id != lessonId {
                LessonButton(kind: .primary, title: L("Next Lesson")) {
                    runner.open(lesson: next.id, source: runner.progress.plan.contains(next.id) ? .plan : .index)
                }
                .help(next.title)
            }
        }
    }

    private var progress: some View {
        HStack(spacing: 14) {
            LessonProgressRing(fraction: runner.fractionComplete, size: 40, lineWidth: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L("\(runner.completedCount) of \(runner.totalCount) lessons done"))
                    .font(theme.font(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)
                Text(verbatim: momentLine)
                    .font(theme.font(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .lessonCard()
        .accessibilityElement(children: .combine)
    }

    private var momentLine: String {
        switch runner.moment {
        case .allDone?: return L("That's every lesson. You know your way around Osaurus now.")
        case .halfway?: return L("You're halfway through. Nice going.")
        case nil:
            return runner.nextLesson.map { L("Up next: \($0.title)") } ?? L("Every lesson in your plan is done.")
        }
    }
}
