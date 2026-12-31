//
//  AutomationFormComponents.swift
//  osaurus
//
//  Form pieces shared by the automation editor. The frequency, time, date
//  and agent pickers moved here from the old Schedules page; the folder and
//  text fields were that page's too.
//

import AppKit
import SwiftUI

// MARK: - Frequency Dropdown Selector

struct FrequencySelector: View {
    @Environment(\.theme) private var theme
    @Binding var selection: ScheduleFrequencyType

    @State private var isHovering = false
    @State private var showingPopover = false

    var body: some View {
        Button(action: { showingPopover.toggle() }) {
            HStack(spacing: 8) {
                Image(systemName: selection.icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.accentColor)

                Text(selection.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)

                Spacer()

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(theme.secondaryText)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                isHovering || showingPopover
                                    ? theme.accentColor.opacity(0.5)
                                    : theme.inputBorder,
                                lineWidth: isHovering || showingPopover ? 1.5 : 1
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("How often", bundle: .module))
        .accessibilityValue(Text(verbatim: selection.displayName))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(ScheduleFrequencyType.allCases, id: \.self) { type in
                    FrequencyOptionRow(
                        type: type,
                        isSelected: selection == type,
                        action: {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                selection = type
                            }
                            showingPopover = false
                        }
                    )
                }
            }
            .padding(6)
            .frame(width: 200)
            .background(theme.primaryBackground)
        }
    }
}

struct FrequencyOptionRow: View {
    @Environment(\.theme) private var theme

    let type: ScheduleFrequencyType
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: type.icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(isSelected ? theme.accentColor : theme.secondaryText)
                    .frame(width: 16)

                Text(type.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        isHovering
                            ? theme.tertiaryBackground
                            : (isSelected ? theme.accentColor.opacity(0.08) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - Schedule Time Picker

struct ScheduleTimePicker: View {
    @Environment(\.theme) private var theme

    @Binding var hour: Int
    @Binding var minute: Int

    @State private var hourText: String = ""
    @State private var minuteText: String = ""
    @State private var isFocused = false
    @FocusState private var hourFocused: Bool
    @FocusState private var minuteFocused: Bool

    private var period: String {
        hour >= 12 ? "PM" : "AM"
    }

    private var displayHour: Int {
        let h = hour % 12
        return h == 0 ? 12 : h
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(theme.accentColor)
                .padding(.leading, 10)

            TextField("", text: $hourText)
                .accessibilityLabel(Text("Hour", bundle: .module))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.primaryText)
                .frame(width: 24)
                .multilineTextAlignment(.center)
                .focused($hourFocused)
                .onAppear {
                    hourText = "\(displayHour)"
                }
                .onChange(of: hour) { _ in
                    if !hourFocused {
                        hourText = "\(displayHour)"
                    }
                }
                .onSubmit { validateHour() }
                .onChange(of: hourFocused) { focused in
                    isFocused = focused || minuteFocused
                    if !focused { validateHour() }
                }
                .onChange(of: hourText) { _ in
                    if hourFocused { commitHourLive() }
                }

            Text(":")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.secondaryText)

            TextField("", text: $minuteText)
                .accessibilityLabel(Text("Minute", bundle: .module))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.primaryText)
                .frame(width: 24)
                .multilineTextAlignment(.center)
                .focused($minuteFocused)
                .onAppear {
                    minuteText = String(format: "%02d", minute)
                }
                .onChange(of: minute) { newValue in
                    if !minuteFocused {
                        minuteText = String(format: "%02d", newValue)
                    }
                }
                .onSubmit { validateMinute() }
                .onChange(of: minuteFocused) { focused in
                    isFocused = hourFocused || focused
                    if !focused { validateMinute() }
                }
                .onChange(of: minuteText) { _ in
                    if minuteFocused { commitMinuteLive() }
                }

            Button(action: togglePeriod) {
                Text(period)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(theme.accentColor.opacity(0.15))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("AM or PM", bundle: .module))
            .accessibilityValue(Text(verbatim: period))
            .padding(.trailing, 8)
        }
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.inputBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isFocused
                                ? theme.accentColor.opacity(0.5)
                                : theme.inputBorder,
                            lineWidth: isFocused ? 1.5 : 1
                        )
                )
        )
    }

    private func validateHour() {
        if let value = Int(hourText), value >= 1, value <= 12 {
            let isPM = hour >= 12
            if value == 12 {
                hour = isPM ? 12 : 0
            } else {
                hour = isPM ? value + 12 : value
            }
        }
        hourText = "\(displayHour)"
    }

    /// Same clamp/AM-PM math as `validateHour`, but never rewrites
    /// `hourText` — leaves the user's in-progress edit alone.
    private func commitHourLive() {
        guard let value = Int(hourText), value >= 1, value <= 12 else { return }
        let isPM = hour >= 12
        if value == 12 {
            hour = isPM ? 12 : 0
        } else {
            hour = isPM ? value + 12 : value
        }
    }

    private func validateMinute() {
        if let value = Int(minuteText), value >= 0, value <= 59 {
            minute = value
        }
        minuteText = String(format: "%02d", minute)
    }

    private func commitMinuteLive() {
        guard let value = Int(minuteText), value >= 0, value <= 59 else { return }
        minute = value
    }

    private func togglePeriod() {
        if hour >= 12 {
            hour -= 12
        } else {
            hour += 12
        }
    }
}

// MARK: - Hourly Minute Picker

struct HourlyMinutePicker: View {
    @Environment(\.theme) private var theme
    @Binding var minute: Int

    @State private var minuteText: String = ""
    @State private var isFocused = false
    @FocusState private var textFieldFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(theme.accentColor)
                .padding(.leading, 10)

            Text(":")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.secondaryText)

            TextField("", text: $minuteText)
                .accessibilityLabel(Text("Minute", bundle: .module))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.primaryText)
                .frame(width: 28)
                .multilineTextAlignment(.center)
                .focused($textFieldFocused)
                .onAppear {
                    minuteText = String(format: "%02d", minute)
                }
                .onChange(of: minute) { newValue in
                    if !textFieldFocused {
                        minuteText = String(format: "%02d", newValue)
                    }
                }
                .onSubmit { validateMinute() }
                .onChange(of: textFieldFocused) { focused in
                    isFocused = focused
                    if !focused { validateMinute() }
                }
                // See `ScheduleTimePicker` — commit live so previews and
                // an immediate Save reflect the typed value without
                // requiring focus loss first.
                .onChange(of: minuteText) { _ in
                    if textFieldFocused { commitMinuteLive() }
                }

            VStack(spacing: 0) {
                Button(action: { incrementMinute() }) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(theme.secondaryText)
                        .frame(width: 20, height: 12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Increase", bundle: .module))

                Button(action: { decrementMinute() }) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(theme.secondaryText)
                        .frame(width: 20, height: 12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Decrease", bundle: .module))
            }
            .padding(.trailing, 8)
        }
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.inputBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isFocused
                                ? theme.accentColor.opacity(0.5)
                                : theme.inputBorder,
                            lineWidth: isFocused ? 1.5 : 1
                        )
                )
        )
    }

    private func validateMinute() {
        if let value = Int(minuteText), value >= 0, value <= 59 {
            minute = value
        }
        minuteText = String(format: "%02d", minute)
    }

    private func commitMinuteLive() {
        guard let value = Int(minuteText), value >= 0, value <= 59 else { return }
        minute = value
    }

    private func incrementMinute() {
        minute = (minute + 1) % 60
        minuteText = String(format: "%02d", minute)
    }

    private func decrementMinute() {
        minute = (minute + 59) % 60
        minuteText = String(format: "%02d", minute)
    }
}

// MARK: - Weekday Button

struct WeekdayButton: View {
    @Environment(\.theme) private var theme

    let day: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    private var dayLetter: String {
        String(Calendar.current.veryShortWeekdaySymbols[day - 1])
    }

    var body: some View {
        Button(action: action) {
            Text(dayLetter)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(
                    isSelected
                        ? theme.ink(on: theme.accentColor)
                        : (isHovering ? theme.primaryText : theme.secondaryText)
                )
                .frame(width: 34, height: 34)
                .background(
                    Circle()
                        .fill(
                            isSelected
                                ? theme.accentColor
                                : (isHovering
                                    ? theme.tertiaryBackground
                                    : theme.inputBackground)
                        )
                        .overlay(
                            Circle()
                                .stroke(
                                    isSelected
                                        ? theme.accentColor
                                        : (isHovering
                                            ? theme.accentColor.opacity(0.3)
                                            : theme.inputBorder),
                                    lineWidth: 1
                                )
                        )
                )
                .scaleEffect(isHovering && !isSelected ? 1.05 : 1.0)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(verbatim: Calendar.current.weekdaySymbols[day - 1]))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - Once Date Picker

struct OnceDatePicker: View {
    @Environment(\.theme) private var theme
    @Binding var selectedDate: Date

    @State private var isHovering = false
    @State private var showingPopover = false

    private var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: selectedDate)
    }

    var body: some View {
        Button(action: { showingPopover.toggle() }) {
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.accentColor)

                Text(formattedDate)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(theme.tertiaryText)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                isHovering || showingPopover
                                    ? theme.accentColor.opacity(0.5)
                                    : theme.inputBorder,
                                lineWidth: isHovering || showingPopover ? 1.5 : 1
                            )
                    )
            )
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text("Date", bundle: .module))
        .accessibilityValue(Text(verbatim: formattedDate))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                DatePicker(
                    "",
                    selection: $selectedDate,
                    in: Date()...,
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(8)
            }
            .background(theme.primaryBackground)
        }
    }
}

// MARK: - Once Time Picker

struct OnceTimePicker: View {
    @Environment(\.theme) private var theme
    @Binding var selectedDate: Date

    @State private var hourText: String = ""
    @State private var minuteText: String = ""
    @State private var isFocused = false
    @FocusState private var hourFocused: Bool
    @FocusState private var minuteFocused: Bool

    private var hour: Int {
        Calendar.current.component(.hour, from: selectedDate)
    }

    private var minute: Int {
        Calendar.current.component(.minute, from: selectedDate)
    }

    private var period: String {
        hour >= 12 ? "PM" : "AM"
    }

    private var displayHour: Int {
        let h = hour % 12
        return h == 0 ? 12 : h
    }

    private func updateHour(_ newHour: Int) {
        var components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: selectedDate)
        components.hour = newHour
        if let newDate = Calendar.current.date(from: components) {
            selectedDate = newDate
        }
    }

    private func updateMinute(_ newMinute: Int) {
        var components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: selectedDate)
        components.minute = newMinute
        if let newDate = Calendar.current.date(from: components) {
            selectedDate = newDate
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(theme.accentColor)
                .padding(.leading, 10)

            TextField("", text: $hourText)
                .accessibilityLabel(Text("Hour", bundle: .module))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.primaryText)
                .frame(width: 24)
                .multilineTextAlignment(.center)
                .focused($hourFocused)
                .onAppear {
                    hourText = "\(displayHour)"
                }
                .onChange(of: hour) { _ in
                    if !hourFocused {
                        hourText = "\(displayHour)"
                    }
                }
                .onSubmit { validateHour() }
                .onChange(of: hourFocused) { focused in
                    isFocused = focused || minuteFocused
                    if !focused { validateHour() }
                }
                .onChange(of: hourText) { _ in
                    if hourFocused { commitHourLive() }
                }

            Text(":")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.secondaryText)

            TextField("", text: $minuteText)
                .accessibilityLabel(Text("Minute", bundle: .module))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.primaryText)
                .frame(width: 24)
                .multilineTextAlignment(.center)
                .focused($minuteFocused)
                .onAppear {
                    minuteText = String(format: "%02d", minute)
                }
                .onChange(of: minute) { newValue in
                    if !minuteFocused {
                        minuteText = String(format: "%02d", newValue)
                    }
                }
                .onSubmit { validateMinute() }
                .onChange(of: minuteFocused) { focused in
                    isFocused = hourFocused || focused
                    if !focused { validateMinute() }
                }
                .onChange(of: minuteText) { _ in
                    if minuteFocused { commitMinuteLive() }
                }

            Button(action: togglePeriod) {
                Text(period)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(theme.accentColor.opacity(0.15))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("AM or PM", bundle: .module))
            .accessibilityValue(Text(verbatim: period))
            .padding(.trailing, 8)
        }
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.inputBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isFocused
                                ? theme.accentColor.opacity(0.5)
                                : theme.inputBorder,
                            lineWidth: isFocused ? 1.5 : 1
                        )
                )
        )
    }

    private func validateHour() {
        if let value = Int(hourText), value >= 1, value <= 12 {
            let isPM = hour >= 12
            if value == 12 {
                updateHour(isPM ? 12 : 0)
            } else {
                updateHour(isPM ? value + 12 : value)
            }
        }
        hourText = "\(displayHour)"
    }

    private func commitHourLive() {
        guard let value = Int(hourText), value >= 1, value <= 12 else { return }
        let isPM = hour >= 12
        if value == 12 {
            updateHour(isPM ? 12 : 0)
        } else {
            updateHour(isPM ? value + 12 : value)
        }
    }

    private func validateMinute() {
        if let value = Int(minuteText), value >= 0, value <= 59 {
            updateMinute(value)
        }
        minuteText = String(format: "%02d", minute)
    }

    private func commitMinuteLive() {
        guard let value = Int(minuteText), value >= 0, value <= 59 else { return }
        updateMinute(value)
    }

    private func togglePeriod() {
        if hour >= 12 {
            updateHour(hour - 12)
        } else {
            updateHour(hour + 12)
        }
    }
}

// MARK: - Month Picker

struct MonthPicker: View {
    @Environment(\.theme) private var theme
    @Binding var selectedMonth: Int

    @State private var isHovering = false
    @State private var showingPopover = false

    private var monthName: String {
        Calendar.current.monthSymbols[selectedMonth - 1]
    }

    var body: some View {
        Button(action: { showingPopover.toggle() }) {
            HStack(spacing: 4) {
                Text(monthName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(theme.secondaryText)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                isHovering || showingPopover
                                    ? theme.accentColor.opacity(0.5)
                                    : theme.inputBorder,
                                lineWidth: isHovering || showingPopover ? 1.5 : 1
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Month", bundle: .module))
        .accessibilityValue(Text(verbatim: monthName))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(1 ... 12, id: \.self) { month in
                    MonthOptionRow(
                        month: month,
                        isSelected: selectedMonth == month,
                        action: {
                            selectedMonth = month
                            showingPopover = false
                        }
                    )
                }
            }
            .padding(6)
            .frame(width: 160)
            .background(theme.primaryBackground)
        }
    }
}

// MARK: - Month Option Row

struct MonthOptionRow: View {
    @Environment(\.theme) private var theme

    let month: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    private var monthName: String {
        Calendar.current.monthSymbols[month - 1]
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(monthName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        isHovering
                            ? theme.tertiaryBackground
                            : (isSelected ? theme.accentColor.opacity(0.1) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - Day of Month Input

struct DayOfMonthPicker: View {
    @Environment(\.theme) private var theme
    @Binding var selectedDay: Int

    @State private var dayText: String = ""
    @State private var isFocused = false
    @FocusState private var textFieldFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            TextField("", text: $dayText)
                .accessibilityLabel(Text("Day of month", bundle: .module))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.primaryText)
                .frame(width: 32)
                .multilineTextAlignment(.center)
                .focused($textFieldFocused)
                .onAppear {
                    dayText = "\(selectedDay)"
                }
                .onChange(of: selectedDay) { newValue in
                    if !textFieldFocused {
                        dayText = "\(newValue)"
                    }
                }
                .onChange(of: dayText) { newValue in
                    if let value = Int(newValue), value >= 1, value <= 31 {
                        selectedDay = value
                    }
                }
                .onSubmit {
                    validateAndUpdateDay()
                }
                .onChange(of: textFieldFocused) { focused in
                    isFocused = focused
                    if !focused {
                        validateAndUpdateDay()
                    }
                }

            VStack(spacing: 0) {
                Button(action: { incrementDay() }) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(theme.secondaryText)
                        .frame(width: 20, height: 12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Increase", bundle: .module))

                Button(action: { decrementDay() }) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(theme.secondaryText)
                        .frame(width: 20, height: 12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Decrease", bundle: .module))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.inputBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isFocused
                                ? theme.accentColor.opacity(0.5)
                                : theme.inputBorder,
                            lineWidth: isFocused ? 1.5 : 1
                        )
                )
        )
    }

    private func validateAndUpdateDay() {
        if let value = Int(dayText) {
            selectedDay = min(max(value, 1), 31)
        }
        dayText = "\(selectedDay)"
    }

    private func incrementDay() {
        selectedDay = selectedDay < 31 ? selectedDay + 1 : 1
        dayText = "\(selectedDay)"
    }

    private func decrementDay() {
        selectedDay = selectedDay > 1 ? selectedDay - 1 : 31
        dayText = "\(selectedDay)"
    }
}

// MARK: - Agent Picker

struct AgentPicker: View {
    @Environment(\.theme) private var theme
    @Binding var selectedTarget: AgentDispatchTarget?
    let agents: [Agent]

    @State private var isHovering = false
    @State private var showingPopover = false

    private var selectedAgentId: UUID? { selectedTarget?.localId }

    private var selectedAgent: Agent? {
        if let id = selectedAgentId {
            return agents.first(where: { $0.id == id })
        }
        return nil
    }

    private var selectedAgentName: String {
        selectedAgent?.name ?? L("Choose an agent")
    }

    private var selectedAgentDescription: String? {
        let desc = selectedAgent?.routingDescription ?? ""
        return desc.isEmpty ? nil : desc
    }

    private var hasDescription: Bool {
        selectedAgentDescription != nil
    }

    private func agentColor(for name: String) -> Color {
        let hue = StableHue.hue(for: name)
        return Color(hue: hue, saturation: 0.6, brightness: 0.8)
    }

    var body: some View {
        Button(action: { showingPopover.toggle() }) {
            HStack(spacing: 12) {
                Circle()
                    .fill(agentColor(for: selectedAgentName).opacity(0.2))
                    .frame(width: 32, height: 32)
                    .overlay(
                        Image(systemName: "person.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(agentColor(for: selectedAgentName))
                    )

                if hasDescription {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedAgentName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(theme.primaryText)

                        Text(selectedAgentDescription!)
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                            .lineLimit(1)
                    }
                } else {
                    Text(selectedAgentName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.primaryText)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.tertiaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                isHovering || showingPopover
                                    ? theme.accentColor.opacity(0.5)
                                    : theme.inputBorder,
                                lineWidth: isHovering || showingPopover ? 1.5 : 1
                            )
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Agent", bundle: .module))
        .accessibilityValue(Text(verbatim: selectedAgentName))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                // No "Default" row: an automation never runs with the built-in agent.
                if agents.isEmpty {
                    Text("Create an agent first, on the Agents page.", bundle: .module)
                        .font(.system(size: 12))
                        .foregroundColor(theme.secondaryText)
                        .padding(10)
                }
                if agents.count > 8 {
                    ScrollView { rows }
                        .frame(height: 380)
                } else {
                    rows
                }
            }
            .padding(8)
            .frame(width: 360)
            .background(theme.primaryBackground)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(agents, id: \.id) { agent in
                AgentOptionRow(
                    name: agent.name,
                    description: agent.routingDescription,
                    isSelected: selectedAgentId == agent.id,
                    action: {
                        selectedTarget = .local(agent.id)
                        showingPopover = false
                    }
                )
            }
        }
    }
}

// MARK: - Agent Option Row

struct AgentOptionRow: View {
    @Environment(\.theme) private var theme

    let name: String
    let description: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.primaryText)

                    if !description.isEmpty {
                        Text(description)
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                            .lineLimit(2)
                    }
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovering ? theme.tertiaryBackground : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - Schedule Frequency Draft

/// The frequency fields of the editor. Every case keeps its own values, so
/// switching back and forth loses nothing.
struct ScheduleFrequencyDraft: Equatable {
    var type: ScheduleFrequencyType = .daily
    var intervalMinutes = 30
    var hour = 9
    var minute = 0
    var dayOfWeek = 2  // Monday
    var dayOfMonth = 1
    var month = 1
    var day = 1
    var date = Date()
    var cron = "0 9 * * *"

    init() {}

    init(_ frequency: ScheduleFrequency) {
        type = frequency.frequencyType
        switch frequency {
        case .once(let date):
            self.date = date
        case .everyNMinutes(let minutes):
            intervalMinutes = minutes
        case .hourly(let minute):
            self.minute = minute
        case .daily(let hour, let minute):
            self.hour = hour
            self.minute = minute
        case .weekly(let dayOfWeek, let hour, let minute):
            self.dayOfWeek = dayOfWeek
            self.hour = hour
            self.minute = minute
        case .monthly(let dayOfMonth, let hour, let minute):
            self.dayOfMonth = dayOfMonth
            self.hour = hour
            self.minute = minute
        case .yearly(let month, let day, let hour, let minute):
            self.month = month
            self.day = day
            self.hour = hour
            self.minute = minute
        case .cron(let expression):
            cron = expression
        }
    }

    var frequency: ScheduleFrequency {
        switch type {
        case .once: .once(date: date)
        case .everyNMinutes: .everyNMinutes(minutes: intervalMinutes)
        case .hourly: .hourly(minute: minute)
        case .daily: .daily(hour: hour, minute: minute)
        case .weekly: .weekly(dayOfWeek: dayOfWeek, hour: hour, minute: minute)
        case .monthly: .monthly(dayOfMonth: dayOfMonth, hour: hour, minute: minute)
        case .yearly: .yearly(month: month, day: day, hour: hour, minute: minute)
        case .cron: .cron(expression: cron)
        }
    }
}

// MARK: - Schedule Frequency Editor

struct ScheduleFrequencyEditor: View {
    @Environment(\.theme) private var theme
    @Binding var draft: ScheduleFrequencyDraft

    private let minuteIntervalChoices = [5, 10, 15, 20, 30, 45]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FrequencySelector(selection: $draft.type)
            options
        }
    }

    @ViewBuilder private var options: some View {
        switch draft.type {
        case .once: once
        case .everyNMinutes: everyNMinutes
        case .hourly:
            field(L("Minute of Hour")) { HourlyMinutePicker(minute: $draft.minute) }
            preview(String(format: L("Every hour at :%@"), String(format: "%02d", draft.minute)))
        case .daily:
            field(L("Time")) { timePicker }
            preview(draft.frequency.displayDescription)
        case .weekly: weekly
        case .monthly: monthly
        case .yearly: yearly
        case .cron: cron
        }
    }

    private var timePicker: some View {
        ScheduleTimePicker(hour: $draft.hour, minute: $draft.minute)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.secondaryText)
            content()
        }
    }

    @ViewBuilder private var once: some View {
        HStack(spacing: 16) {
            field(L("Date")) { OnceDatePicker(selectedDate: $draft.date) }
            field(L("Time")) { OnceTimePicker(selectedDate: $draft.date) }
            Spacer()
        }
        preview(
            draft.date.formatted(date: .complete, time: .shortened),
            isError: draft.date <= Date())
        if draft.date <= Date() {
            Text("Pick a time that is still to come.", bundle: .module)
                .font(.system(size: 11))
                .foregroundColor(theme.warningColor)
        }
    }

    @ViewBuilder private var everyNMinutes: some View {
        field(L("Interval")) {
            HStack(spacing: 6) {
                ForEach(minuteIntervalChoices, id: \.self) { interval in
                    let selected = draft.intervalMinutes == interval
                    Button {
                        draft.intervalMinutes = interval
                    } label: {
                        Text(verbatim: "\(interval)m")
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundColor(selected ? theme.ink(on: theme.accentColor) : theme.secondaryText)
                            .frame(minWidth: 40, minHeight: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(selected ? theme.accentColor : theme.inputBackground))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(selected ? theme.accentColor : theme.inputBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: String(format: L("Every %d minutes"), interval)))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        preview(String(format: L("Every %d minutes"), draft.intervalMinutes))
    }

    @ViewBuilder private var weekly: some View {
        field(L("Day of Week")) {
            HStack(spacing: 6) {
                ForEach(1...7, id: \.self) { day in
                    WeekdayButton(day: day, isSelected: draft.dayOfWeek == day) { draft.dayOfWeek = day }
                }
            }
        }
        field(L("Time")) { timePicker }
        preview(draft.frequency.displayDescription)
    }

    @ViewBuilder private var monthly: some View {
        HStack(spacing: 16) {
            field(L("Day of Month")) { DayOfMonthPicker(selectedDay: $draft.dayOfMonth) }
            field(L("Time")) { timePicker }
            Spacer()
        }
        Text("If the day doesn't exist in a month, it will run on the last day.", bundle: .module)
            .font(.system(size: 10))
            .foregroundColor(theme.tertiaryText)
        preview(draft.frequency.displayDescription)
    }

    @ViewBuilder private var yearly: some View {
        HStack(spacing: 12) {
            field(L("Month")) { MonthPicker(selectedMonth: $draft.month) }
            field(L("Day")) { DayOfMonthPicker(selectedDay: $draft.day) }
            field(L("Time")) { timePicker }
            Spacer()
        }
        preview(draft.frequency.displayDescription)
    }

    @ViewBuilder private var cron: some View {
        field(L("Cron Expression")) {
            AutomationTextField(
                label: L("Cron Expression"), placeholder: "15 0,7 * * 1-5", text: $draft.cron, icon: "terminal")
        }
        Text("Format: minute hour day-of-month month day-of-week", bundle: .module)
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(theme.secondaryText)
        Text("Supports standard 5 field format with * , - and / operators", bundle: .module)
            .font(.system(size: 10))
            .foregroundColor(theme.tertiaryText)
        if let next = CronParser(draft.cron)?.nextDate(after: Date()) {
            preview(
                String(format: L("Next run: %@"), next.formatted(date: .abbreviated, time: .shortened)))
        } else {
            preview(L("Invalid cron expression"), isError: true)
        }
    }

    private func preview(_ text: String, isError: Bool = false) -> some View {
        let tint = isError ? theme.errorColor : theme.accentColor
        return HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "repeat")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(tint)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isError ? theme.errorColor : theme.primaryText)
            Spacer()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(tint.opacity(0.2), lineWidth: 1))
    }
}

// MARK: - Folder Field

/// A folder chosen with the system panel, for a working folder or a watched one.
struct AutomationFolderField: View {
    @Environment(\.theme) private var theme

    @Binding var path: String?
    @Binding var bookmark: Data?
    /// The setting's name, for VoiceOver. Already localized.
    let accessibilityName: String
    var placeholder: String = L("No folder selected")
    var panelTitle: String = L("Select Working Directory")

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: path == nil ? "folder.badge.questionmark" : "folder.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(path == nil ? theme.tertiaryText : theme.accentColor)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(path == nil ? theme.tertiaryBackground : theme.accentColor.opacity(0.1)))
                .accessibilityHidden(true)
            if let path {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: URL(fileURLWithPath: path).lastPathComponent)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.primaryText)
                        .lineLimit(1)
                    Text(verbatim: path)
                        .font(.system(size: 10))
                        .foregroundColor(theme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
                Text(verbatim: placeholder)
                    .font(.system(size: 13))
                    .foregroundColor(theme.placeholderText)
            }
            Spacer()
            if path != nil {
                Button {
                    path = nil
                    bookmark = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(theme.tertiaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Remove folder", bundle: .module))
            }
            Button(action: choose) {
                Text("Browse", bundle: .module)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.accentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(theme.accentColor.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: accessibilityName))
        }
        .padding(10)
        .settingsControlSurface(theme)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = panelTitle
        panel.prompt = L("Select")
        Task { @MainActor in
            guard await panel.beginModal() == .OK, let url = panel.url else { return }
            // The Intel app is not sandboxed, so making a security-scoped
            // bookmark can fail; the path alone is what the engine uses then.
            bookmark = try? url.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            path = url.path
        }
    }
}

// MARK: - Text Fields

struct AutomationTextField: View {
    @Environment(\.theme) private var theme

    /// The field's name, for VoiceOver. Already localized.
    let label: String
    let placeholder: String
    @Binding var text: String
    var icon: String? = nil

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isFocused ? theme.accentColor : theme.tertiaryText)
                    .frame(width: 16)
                    .accessibilityHidden(true)
            }
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(verbatim: placeholder)
                        .font(.system(size: 13))
                        .foregroundColor(theme.placeholderText)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundColor(theme.primaryText)
                    .focused($isFocused)
                    .accessibilityLabel(Text(verbatim: label))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .settingsControlSurface(theme, isFocused: isFocused)
    }
}

struct AutomationTextEditor: View {
    @Environment(\.theme) private var theme

    let label: String
    let placeholder: String
    @Binding var text: String
    var minHeight: CGFloat = 90

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(verbatim: placeholder)
                    .font(.system(size: 13))
                    .foregroundColor(theme.placeholderText)
                    .padding(.top, 12)
                    .padding(.leading, 16)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            TextEditor(text: $text)
                .font(.system(size: 13))
                .foregroundColor(theme.primaryText)
                .scrollContentBackground(.hidden)
                .frame(minHeight: minHeight, maxHeight: max(minHeight, 150))
                .padding(12)
                .accessibilityLabel(Text(verbatim: label))
        }
        .settingsControlSurface(theme)
    }
}

// MARK: - Button Styles

/// The sheet's main button. Off, it looks off.
struct AutomationPrimaryButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(isEnabled ? theme.action.primary.default.foreground : theme.tertiaryText)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isEnabled ? theme.action.primary.default.background : theme.tertiaryBackground))
            .opacity(configuration.isPressed ? 0.8 : 1.0)
    }
}

struct AutomationSecondaryButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(isEnabled ? theme.primaryText : theme.tertiaryText)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.tertiaryBackground))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.inputBorder, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.8 : 1.0)
    }
}
