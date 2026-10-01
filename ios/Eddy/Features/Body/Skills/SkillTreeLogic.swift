import Foundation

struct SkillStepNode: Sendable, Equatable {
    let id: String
    let sort: Int
    /// May include steps of other skills; those are ignored for navigation.
    let requires: [String]
}

enum SkillStepStatus: String, Sendable {
    case done, current, next, locked
}

extension SkillStep {
    var node: SkillStepNode { SkillStepNode(id: id, sort: sort, requires: requiresStepIds) }
}

/// Mirror of backend/src/engine/skill-graph.ts. Every function takes one skill's steps.
enum SkillTreeLogic {
    static func sorted(_ steps: [SkillStepNode]) -> [SkillStepNode] {
        steps.sorted { $0.sort < $1.sort }
    }

    static func firstStepId(_ steps: [SkillStepNode]) -> String? {
        sorted(steps).first?.id
    }

    static func successors(of id: String, in steps: [SkillStepNode]) -> [SkillStepNode] {
        sorted(steps).filter { $0.requires.contains(id) }
    }

    static func nextStepId(from current: String?, in steps: [SkillStepNode]) -> String? {
        guard let current, steps.contains(where: { $0.id == current }) else { return firstStepId(steps) }
        return successors(of: current, in: steps).first?.id
    }

    static func previousStepId(from current: String?, in steps: [SkillStepNode]) -> String? {
        guard let current, let step = steps.first(where: { $0.id == current }) else { return nil }
        let required = Set(step.requires)
        return sorted(steps).last(where: { required.contains($0.id) })?.id
    }

    static func ancestors(of id: String, in steps: [SkillStepNode]) -> Set<String> {
        let byId = Dictionary(uniqueKeysWithValues: steps.map { ($0.id, $0) })
        var seen = Set<String>()
        var stack = byId[id]?.requires ?? []
        while let next = stack.popLast() {
            guard let step = byId[next], seen.insert(next).inserted else { continue }
            stack.append(contentsOf: step.requires)
        }
        return seen
    }

    static func status(of id: String, current: String?, in steps: [SkillStepNode]) -> SkillStepStatus {
        let ids = Set(steps.map(\.id))
        guard let current, ids.contains(current) else {
            let isRoot = steps.first { $0.id == id }.map { !$0.requires.contains(where: ids.contains) } ?? false
            return isRoot ? .next : .locked
        }
        if id == current { return .current }
        if ancestors(of: current, in: steps).contains(id) { return .done }
        if successors(of: current, in: steps).contains(where: { $0.id == id }) { return .next }
        return .locked
    }

    /// The in-skill prerequisite when it is not the step just before this one by sort (a branch point).
    static func branchParent(of step: SkillStepNode, in steps: [SkillStepNode]) -> String? {
        let ordered = sorted(steps)
        guard let index = ordered.firstIndex(where: { $0.id == step.id }), index > 0 else { return nil }
        let ids = Set(steps.map(\.id))
        let inSkill = step.requires.filter(ids.contains)
        guard let parent = inSkill.first, !inSkill.contains(ordered[index - 1].id) else { return nil }
        return parent
    }

    static func advances(in history: [SkillStepHistoryEntry], nodes: [SkillStepNode], since: Date) -> Int {
        let sortById = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.sort) })
        let ordered = history.sorted { $0.at < $1.at }
        var count = 0
        for (previous, entry) in zip(ordered, ordered.dropFirst()) {
            guard let a = sortById[previous.stepId], let b = sortById[entry.stepId] else { continue }
            if b > a && entry.at > since { count += 1 }
        }
        return count
    }
}
