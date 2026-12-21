import Foundation

enum DemoData {
    static func make(now: Date = .now, zone: TimeZone = .current) -> AnalysisResult {
        let calendar = SleepDay.calendar(in: zone)
        let morning = calendar.startOfDay(for: now)
        var sleep: [SleepInput] = []
        var vitals: [VitalReading] = []
        var workouts: [RecordedWorkout] = []
        let rhythm: [(SleepStage, Int)] = [
            (.core, 38), (.deep, 44), (.core, 42), (.rem, 22), (.awake, 9),
            (.core, 38), (.deep, 22), (.core, 50), (.rem, 37), (.gap, 8),
            (.core, 43), (.awake, 6), (.rem, 34), (.core, 51), (.rem, 27)
        ]
        for age in 0..<50 where age != 5 && age != 17 {
            let day = calendar.date(byAdding: .day, value: -age, to: morning) ?? morning
            let lateShift = age < 4 ? 110 + [25, 0, 15, 5][age] : 0
            let wake = day.addingTimeInterval(Double(420 + age * 7 % 35 + lateShift) * 60)
            let minutes = rhythm.map(\.1).reduce(0, +) + age * 13 % 70
            let start = wake.addingTimeInterval(Double(-minutes) * 60)
            let workedOutLate = [0, 2, 4, 6].contains(age)
            if workedOutLate {
                workouts.append(RecordedWorkout(end: start.addingTimeInterval(Double(-(72 + age * 5)) * 60)))
            }
            var cursor = start
            for (index, entry) in rhythm.enumerated() {
                let length = entry.1 + (index == 0 ? age * 13 % 70 : 0)
                let end = cursor.addingTimeInterval(Double(length) * 60)
                if entry.0 != .gap {
                    sleep.append(SleepInput(start: cursor, end: end, stage: entry.0, source: "Sample",
                                            isAppleWatch: true, timeZone: zone))
                }
                cursor = end
            }
            sleep.append(SleepInput(start: start.addingTimeInterval(-15 * 60), end: wake.addingTimeInterval(5 * 60),
                                    stage: .inBed, source: "Sample", isAppleWatch: true, timeZone: zone))
            for minute in stride(from: 5, to: minutes, by: 6) {
                let time = start.addingTimeInterval(Double(minute) * 60)
                let wave = sin(Double(minute) / 19)
                let pulse = (workedOutLate ? 63.0 : 53 + Double(age % 5)) + 5 * wave
                vitals.append(point(.heartRate, pulse, at: time))
                if minute % 12 == 5 {
                    vitals.append(point(.respiratoryRate, 13 + Double(age % 4) * 0.4 + 1.2 * wave, at: time))
                    vitals.append(point(.rmssd, 51 + Double(age % 7) * 2 + 7 * wave, at: time))
                }
                if minute % 36 == 5 {
                    vitals.append(point(.sdnn, 59 + Double(age % 6) * 3 + 9 * wave, at: time))
                }
                if minute % 72 == 5 {
                    vitals.append(point(.oxygen, 97 + Double(age % 4) * 0.3 + wave, at: time))
                }
            }
            vitals.append(VitalReading(id: UUID(), kind: .temperature, start: start, end: wake,
                                       value: 35.7 + Double(age % 7) * 0.08))
            vitals.append(VitalReading(id: UUID(), kind: .disturbances, start: start, end: wake,
                                       value: Double(age % 5), category: .notElevated))
        }
        let nap = morning.addingTimeInterval(13 * 60 * 60)
        sleep.append(SleepInput(start: nap, end: nap.addingTimeInterval(34 * 60),
                                stage: .asleep, source: "Sample", isAppleWatch: true, timeZone: zone))
        return SleepAnalysis.reports(sessions: SleepAnalysis.sessions(from: sleep, fallbackZone: zone),
                                     readings: vitals, workouts: workouts)
    }

    private static func point(_ kind: Vital, _ value: Double, at time: Date) -> VitalReading {
        VitalReading(id: UUID(), kind: kind, start: time, end: time, value: value)
    }
}
