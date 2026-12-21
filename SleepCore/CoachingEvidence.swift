import Foundation

struct ResearchSource: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case consensus = "Consensus / guideline"
        case review = "Systematic review / meta-analysis"
        case experiment = "Controlled experiment"
        case cohort = "Observational study"
        case validation = "Validation study"
        case methods = "Review / measurement methods"
        case official = "Official guidance"
        case regulatory = "Regulatory validation"

        var peerReviewed: Bool { self != .official && self != .regulatory }
    }

    let title: String
    let publication: String
    let kind: Kind
    let url: URL
    let takeaway: String

    var id: URL { url }

    init(_ title: String, _ publication: String, _ kind: Kind, _ url: String, _ takeaway: String) {
        self.title = title
        self.publication = publication
        self.kind = kind
        self.url = URL(string: url)!
        self.takeaway = takeaway
    }
}

/// Curated, locally bundled evidence. Multiple studies may support a single
/// coaching policy. Personal pattern thresholds and trial steps are app
/// heuristics; clinical guidelines guide escalation and interpretation.
enum CoachingEvidence: String, CaseIterable, Sendable {
    case duration, regularity, sleepHabits, exercise, temperature, vitals, breathing, measurement

    static let adultSleepMinutes = 420
    static let lateWorkoutMinutes = 240.0
    static let regularityMinutes = 60.0
    static let latencyMinutes = 30.0
    static let awakeMinutes = 30.0

    static var peerReviewedCount: Int {
        allCases.flatMap(\.sources).count { $0.kind.peerReviewed }
    }

    var title: String {
        switch self {
        case .duration: "Sleep duration"
        case .regularity: "Sleep timing & regularity"
        case .sleepHabits: "Sleep continuity & habits"
        case .exercise: "Workout timing"
        case .temperature: "Temperature & sleep"
        case .vitals: "Heart rate, HRV & vitals"
        case .breathing: "Breathing & oxygen"
        case .measurement: "Watch measurement accuracy"
        }
    }

    var application: String {
        switch self {
        case .duration:
            "Use a general adult duration goal, detect repeated short nights and adapt achievable sleep opportunities. A single short night or the user's subjective sleepiness cannot establish a chronic problem."
        case .regularity:
            "Compare timing within the same local clock and account for duration. A stable late schedule alone does not justify an earlier target; sustained regularity can retire an active timing goal."
        case .sleepHabits:
            "Use repeated recorded interruptions and estimated latency when matching in-bed records exist. Try environmental or wind-down changes, including passive warming if appropriate, then suggest professional review when difficulties persist."
        case .exercise:
            "Compare measured pulse after late workouts with earlier or no-recorded-late-workout nights. Preserve the benefits of exercise and offer timing or intensity experiments only when the user's observations support one."
        case .temperature:
            "Treat wrist readings as personal changes. Consider bedroom comfort without assuming ambient or core temperature."
        case .vitals:
            "Use separate RMSSD and SDNN baselines, sufficient samples, and persistent or overlapping deviations. Multiple physiological changes can be informative but cannot identify a particular illness or its cause."
        case .breathing:
            "Use Apple's reported breathing categories, review repeated changes and defer clinical interpretation to appropriate evaluation. Sparse oxygen readings are individual observations."
        case .measurement:
            "Preserve coverage and source distinctions. Judge sleep-wake and vital patterns conservatively, keep stage estimates descriptive and avoid diagnosis from consumer measurements."
        }
    }

    var sources: [ResearchSource] {
        switch self {
        case .duration:
            [
                ResearchSource("Recommended adult sleep duration", "Watson et al. · J Clin Sleep Med · 2015", .consensus,
                    "https://pmc.ncbi.nlm.nih.gov/articles/PMC4442216/",
                    "The AASM and SRS recommend seven or more hours regularly for healthy adults, with individual variation."),
                ResearchSource("Neurocognitive effects of sleep restriction", "Lowe et al. · Neurosci Biobehav Rev · 2017", .review,
                    "https://pubmed.ncbi.nlm.nih.gov/28757454/",
                    "Experimental sleep restriction impairs cognitive function, supporting attention to repeated short nights."),
                ResearchSource("Short sleep and health outcomes", "Itani et al. · Sleep Med · 2017", .review,
                    "https://pubmed.ncbi.nlm.nih.gov/27743803/",
                    "Habitually short sleep is associated with adverse health outcomes across population studies."),
                ResearchSource("Accumulating sleep restriction", "Van Dongen et al. · Sleep · 2003", .experiment,
                    "https://pubmed.ncbi.nlm.nih.gov/12683469/",
                    "Repeated restricted nights led to accumulating performance deficits, even as perceived sleepiness stabilized.")
            ]
        case .regularity:
            [
                ResearchSource("Sleep timing and regularity consensus", "Sletten et al. · Sleep Health · 2023", .consensus,
                    "https://pubmed.ncbi.nlm.nih.gov/37684151/",
                    "Consistent daily sleep and wake timing supports health and performance; recovery sleep may help after insufficient sleep."),
                ResearchSource("Sleep regularity and cardiovascular events", "Huang et al. · J Am Coll Cardiol · 2020", .cohort,
                    "https://pubmed.ncbi.nlm.nih.gov/32138974/",
                    "The MESA cohort found associations between irregular sleep timing or duration and subsequent cardiovascular events."),
                ResearchSource("Sleep regularity and mortality", "Windred et al. · Sleep · 2024", .cohort,
                    "https://pubmed.ncbi.nlm.nih.gov/37738616/",
                    "UK Biobank data associated greater regularity with better long-term outcomes, supporting attention to timing as well as duration."),
                ResearchSource("Irregular schedules and circadian timing", "Phillips et al. · Sci Rep · 2017", .cohort,
                    "https://pubmed.ncbi.nlm.nih.gov/28607474/",
                    "In students, irregular schedules were associated with later circadian timing and poorer academic performance.")
            ]
        case .sleepHabits:
            [
                ResearchSource("Sleep quality consensus", "Ohayon et al. · Sleep Health · 2017", .consensus,
                    "https://pubmed.ncbi.nlm.nih.gov/28346153/",
                    "Sleep continuity, latency, recorded awakenings and efficiency are useful components of sleep quality."),
                ResearchSource("Effects of experimentally fragmented sleep", "Roehrs et al. · Sleep · 1994", .experiment,
                    "https://pubmed.ncbi.nlm.nih.gov/7991955/",
                    "The laboratory experiment examined daytime alertness and performance after fragmented sleep with unchanged sleep duration."),
                ResearchSource("Fragmentation and metabolic physiology", "Stamatakis & Punjabi · Chest · 2010", .experiment,
                    "https://pubmed.ncbi.nlm.nih.gov/19542260/",
                    "Experimentally interrupted sleep affected glucose regulation in healthy adults; repeated disruption merits attention beyond total hours."),
                ResearchSource("Behavioral treatment of chronic insomnia", "Edinger et al. · J Clin Sleep Med · 2021", .consensus,
                    "https://pubmed.ncbi.nlm.nih.gov/33164742/",
                    "Multicomponent CBT-I is recommended for diagnosed chronic insomnia. Persistent difficulties warrant appropriate evaluation beyond sleep-hygiene advice."),
                ResearchSource("Passive warming before bed", "Haghayegh et al. · Sleep Med Rev · 2019", .review,
                    "https://pubmed.ncbi.nlm.nih.gov/31102877/",
                    "The review found evidence that a comfortably warm bath or shower before bed can support sleep onset."),
                ResearchSource("Healthy sleep habits", "NIH / NHLBI · 2022", .official,
                    "https://www.nhlbi.nih.gov/health/sleep-deprivation/healthy-sleep-habits",
                    "A consistent schedule, sufficient opportunity, a quiet wind-down and a comfortable dark bedroom support sleep.")
            ]
        case .exercise:
            [
                ResearchSource("Evening exercise timing and sleeping physiology", "Leota et al. · Nat Commun · 2025", .cohort,
                    "https://www.nature.com/articles/s41467-025-58271-x",
                    "A study of over four million nights associated harder and later exercise with poorer sleep, higher sleeping pulse and lower HRV."),
                ResearchSource("Evening exercise and sleep", "Stutz et al. · Sports Med · 2019", .review,
                    "https://pubmed.ncbi.nlm.nih.gov/30374942/",
                    "Evening exercise generally did not worsen sleep in the included experiments; vigorous exercise very close to bedtime could affect it."),
                ResearchSource("High-intensity evening exercise", "Frimpong et al. · Sleep Med Rev · 2021", .review,
                    "https://pubmed.ncbi.nlm.nih.gov/34416428/",
                    "Pooled studies in healthy adults generally found no nighttime sleep disruption from high-intensity exercise ending two to four hours before bed."),
                ResearchSource("Physical activity and sleep", "Kredlow et al. · J Behav Med · 2015", .review,
                    "https://pubmed.ncbi.nlm.nih.gov/25596964/",
                    "Across controlled studies, activity and regular exercise generally offered sleep benefits, so timing changes should preserve exercise itself.")
            ]
        case .temperature:
            [
                ResearchSource("Thermal environment and circadian sleep", "Okamoto-Mizuno & Mizuno · J Physiol Anthropol · 2012", .methods,
                    "https://pubmed.ncbi.nlm.nih.gov/22738673/",
                    "Thermal discomfort can influence awakenings and sleep stages; environmental effects vary with bedding and conditions."),
                ResearchSource("Heat and sleep across countries", "Minor et al. · One Earth · 2022", .cohort,
                    "https://doi.org/10.1016/j.oneear.2022.04.008",
                    "Warmer nighttime environments were associated with shorter sleep, often through later onset. Wrist readings do not reveal room temperature."),
                ResearchSource("Nightly wrist temperature", "Apple Support", .official,
                    "https://support.apple.com/en-us/102674",
                    "Environmental, lifestyle and physiological factors can influence wrist temperature. The sensor tracks nightly changes at the wrist.")
            ]
        case .vitals:
            [
                ResearchSource("Heart rate variability measurement standards", "ESC / NASPE Task Force · Circulation · 1996", .consensus,
                    "https://pubmed.ncbi.nlm.nih.gov/8598068/",
                    "HRV measures describe different aspects of beat-to-beat variation and depend on measurement duration and conditions."),
                ResearchSource("Understanding HRV metrics", "Shaffer & Ginsberg · Front Public Health · 2017", .methods,
                    "https://pubmed.ncbi.nlm.nih.gov/29034226/",
                    "RMSSD and SDNN are distinct metrics; interpretation depends on recording duration, age and other influences."),
                ResearchSource("HRV research and reporting methods", "Laborde et al. · Front Psychol · 2017", .methods,
                    "https://pubmed.ncbi.nlm.nih.gov/28265249/",
                    "Consistent recording conditions and reporting are important for interpreting changes in HRV."),
                ResearchSource("Personal physiological monitoring", "Li et al. · PLoS Biol · 2017", .cohort,
                    "https://pubmed.ncbi.nlm.nih.gov/28081144/",
                    "Longitudinal wearable measurements can reveal unusual personal physiological signals, motivating individualized rather than population-only comparisons."),
                ResearchSource("Wearable physiological changes around illness", "Mishra et al. · Nat Biomed Eng · 2020", .cohort,
                    "https://pubmed.ncbi.nlm.nih.gov/33208926/",
                    "Physiological deviations were observed around illness in a research cohort. Individual changes require context and cannot establish their cause."),
                ResearchSource("Overnight vitals", "Apple Watch User Guide", .official,
                    "https://support.apple.com/guide/watch/vitals-apd15aa7ed96/watchos",
                    "Several concurrent vital deviations can be meaningful; medications, illness and altitude are among possible explanations.")
            ]
        case .breathing:
            [
                ResearchSource("Diagnostic testing for sleep apnea", "Kapur et al. · J Clin Sleep Med · 2017", .consensus,
                    "https://pubmed.ncbi.nlm.nih.gov/28162150/",
                    "The AASM requires appropriate sleep testing and clinical evaluation for diagnosis; a consumer pattern alone cannot establish sleep apnea."),
                ResearchSource("Apple Watch oxygen saturation accuracy", "Windisch et al. · Cureus · 2023", .review,
                    "https://pubmed.ncbi.nlm.nih.gov/36974257/",
                    "A review of Series 6 studies found occasional substantial oxygen-reading outliers, supporting cautious interpretation of isolated readings."),
                ResearchSource("Watch pulse and oxygen comparison in lung disease", "Pipek et al. · Sci Rep · 2021", .validation,
                    "https://pubmed.ncbi.nlm.nih.gov/34556765/",
                    "The study compared Series 6 readings with commercial oximeters in people with lung disease, illustrating the need for device-specific validation."),
                ResearchSource("Sleep apnea notifications", "Apple Support", .official,
                    "https://support.apple.com/en-us/120031",
                    "Apple labels nightly disturbances and separately evaluates the longer-term pattern for notifications."),
                ResearchSource("Sleep apnea notification validation", "FDA · K240929 · 2024", .regulatory,
                    "https://www.accessdata.fda.gov/cdrh_docs/pdf24/K240929.pdf",
                    "The authorized notification's clinical validation had imperfect sensitivity; the reported category cannot establish or exclude a diagnosis.")
            ]
        case .measurement:
            [
                ResearchSource("Consumer sleep technology position", "Khosla et al. · J Clin Sleep Med · 2018", .consensus,
                    "https://pubmed.ncbi.nlm.nih.gov/29734997/",
                    "Consumer sleep recordings can promote discussion and engagement. Clinical diagnosis requires validated methods."),
                ResearchSource("Wearable sleep technology in research", "de Zambotti et al. · Med Sci Sports Exerc · 2019", .methods,
                    "https://pubmed.ncbi.nlm.nih.gov/30789439/",
                    "Wearable measurements can support longitudinal research, with device-specific limitations in sleep estimation."),
                ResearchSource("Consumer tracker comparison with polysomnography", "Chinoy et al. · Sleep · 2021", .validation,
                    "https://pubmed.ncbi.nlm.nih.gov/33378539/",
                    "Laboratory comparisons found differences across devices and outcomes, motivating conservative interpretation of consumer sleep-stage estimates."),
                ResearchSource("Sleep, pulse and HRV wearable validation", "Miller et al. · Sensors · 2022", .validation,
                    "https://pubmed.ncbi.nlm.nih.gov/36016077/",
                    "Comparisons with laboratory recordings found varying agreement across devices, especially for wake and sleep stages."),
                ResearchSource("Apple Watch Series 8 comparison with laboratory recordings", "Jaworski & Park · IEEE EMBC · 2023", .validation,
                    "https://pubmed.ncbi.nlm.nih.gov/38083143/",
                    "Series 8 distinguished sleep from wake better than detailed stages; the comparison also examined cardiorespiratory measurements.")
            ]
        }
    }

    static func source(for kind: SleepPattern.Kind) -> Self {
        switch kind {
        case .shortSleep: .duration
        case .lateOnset, .variableWake, .variableOnset: .regularity
        case .interruptedSleep, .longLatency: .sleepHabits
        case .warmerWrist: .temperature
        case .lateWorkout: .exercise
        case .unusualVitals: .vitals
        case .breathingDisturbances: .breathing
        }
    }

    static func context(for kind: SleepPattern.Kind) -> String {
        switch kind {
        case .lateOnset: "Later sleep can reduce sleep opportunity when wake time stays fixed."
        case .shortSleep: "Repeated short nights can accumulate performance and health effects."
        case .variableWake, .variableOnset: "Steadier timing supports your body clock and long-term health."
        case .interruptedSleep: "Fragmented sleep can affect daytime alertness even when total sleep is adequate."
        case .longLatency: "A calmer wind-down may help. Persistently difficult sleep onset deserves attention."
        case .warmerWrist: "Sleep environment, exercise and physiological changes can all affect wrist temperature."
        case .lateWorkout: "Exercise generally benefits sleep, but harder sessions close to bedtime may raise sleeping pulse."
        case .unusualVitals: "Illness, recent exertion and other changes can affect overnight vital readings."
        case .breathingDisturbances: "Several factors affect disturbances. Apple's separate sleep apnea evaluation uses longer-term data."
        }
    }
}
