import Foundation

struct Stats: Decodable {
    let counts: Counts
    let costs: [StepCost]
    let totalUsd: Double
    let eval: EvalRun?
}

struct Counts: Decodable {
    let moments: Int
    let frames: Int
    let facts: Int
}

struct StepCost: Decodable, Identifiable {
    let step: String
    let calls: Int
    let usd: Double

    var id: String { step }
}

struct EvalRun: Decodable {
    let run: String
    let model: String
    let judge: String
    let scores: [String: Scores]
}

struct Scores: Decodable {
    let questions: Int
    let score: Double
    let seconds: Double
    let usd: Double
}
