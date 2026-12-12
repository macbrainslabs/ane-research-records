//  state_placement.swift — authoritative per-op MLComputePlan probe. Answers two things:
//   (1) where does the KV-STATE machinery (read_state/slice_update/write_state) get placed — ANE/CPU/GPU/nil?
//   (2) ANE share by COST (estimatedCost.weight), not just op-count — answers "99.5% is count not cost".
//  Recurses nested blocks. Build: swiftc -O state_placement.swift -o state_placement
//  Run: ./state_placement <model.mlmodelc> [all|ane]

import CoreML
import Foundation

guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write("usage: state_placement <compiled.mlmodelc> [all|ane]\n".data(using: .utf8)!); exit(1)
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let unitsArg = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "ane"

@available(macOS 14.4, *)
func deviceLabel(_ d: MLComputeDevice) -> String {
    switch d {
    case .neuralEngine: return "ANE"
    case .gpu:          return "GPU"
    case .cpu:          return "CPU"
    @unknown default:   return "other"
    }
}

struct Agg { var count = 0; var byDev: [String:Int] = [:]; var weight = 0.0; var wByDev: [String:Double] = [:] }

@available(macOS 14.4, *)
func run() async {
    do {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = (unitsArg == "all") ? .all : .cpuAndNeuralEngine
        let plan = try await MLComputePlan.load(contentsOf: url, configuration: cfg)
        guard case let .program(program) = plan.modelStructure else { print("not a MIL program"); return }

        var table: [String: Agg] = [:]
        func walk(_ ops: [MLModelStructure.Program.Operation]) {
            for op in ops {
                let bucket = plan.deviceUsage(for: op).map { deviceLabel($0.preferred) } ?? "nil"
                let w = plan.estimatedCost(of: op)?.weight ?? 0
                var a = table[op.operatorName] ?? Agg()
                a.count += 1; a.byDev[bucket, default: 0] += 1
                a.weight += w; a.wByDev[bucket, default: 0] += w
                table[op.operatorName] = a
                for blk in op.blocks { walk(blk.operations) }
            }
        }
        for (_, fn) in program.functions { walk(fn.block.operations) }

        func line(_ name: String) {
            guard let a = table[name] else { print(String(format: "  %-22@ (absent)", name as NSString)); return }
            let devs = ["ANE","CPU","GPU","other","nil"].compactMap { (a.byDev[$0] ?? 0) > 0 ? "\($0)=\(a.byDev[$0]!)" : nil }
            print(String(format: "  %-22@ count=%-4d  %@   costW=%.3f", name as NSString, a.count, devs.joined(separator: " "), a.weight))
        }

        print("model: \(url.lastPathComponent)   units=\(cfg.computeUnits == .all ? ".all" : ".cpuAndNeuralEngine")")
        print("=== STATE MACHINERY (the question) ===")
        for s in ["read_state","slice_update","write_state","coreml_update_state"] { line(s) }
        print("=== ops Opus read as 'concat-cache' ===")
        for s in ["slice_by_index","tile","select","concat"] { line(s) }
        print("=== ALL op types matching state/slice/read/write/update (real prefixed names) ===")
        for name in table.keys.sorted() where ["state","slice","read","write","update"].contains(where: { name.lowercased().contains($0) }) { line(name) }

        var devCount: [String:Int] = [:], devW: [String:Double] = [:]
        for (_, a) in table { for (k,v) in a.byDev { devCount[k, default:0] += v }; for (k,v) in a.wByDev { devW[k, default:0] += v } }
        let totC = max(devCount.values.reduce(0,+), 1)
        let totW = max(devW.values.reduce(0,+), 0.0001)
        print("=== grand tally: COUNT vs COST-WEIGHT by device ===")
        for k in ["ANE","CPU","GPU","other","nil"] where (devCount[k] ?? 0) > 0 {
            print(String(format: "  %-6@ count=%-5d (%.1f%%)   costW=%.3f (%.1f%%)",
                k as NSString, devCount[k]!, Double(devCount[k]!)*100/Double(totC), devW[k] ?? 0, (devW[k] ?? 0)*100/totW))
        }
    } catch {
        FileHandle.standardError.write("load failed: \(error)\n".data(using: .utf8)!)
    }
}

if #available(macOS 14.4, *) { await run() } else { print("needs macOS 14.4+") }
