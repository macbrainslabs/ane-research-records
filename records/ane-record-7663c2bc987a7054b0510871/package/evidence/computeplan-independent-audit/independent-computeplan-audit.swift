// independent-computeplan-audit.swift — second implementation of the v0.6.0
// MLComputePlan preferred-device count derivation. It does not reuse
// state_placement.swift logic or output parsing. Build: xcrun swiftc -O.
// Usage: independent-computeplan-audit <model.mlmodelc> <operation-table.out>
import CoreML
import CryptoKit
import Foundation

struct OpRow {
    let ordinal: Int
    let path: String
    let operatorName: String
    let preferredDevice: String
    let costWeight: Double
}

func sha256Hex(_ data: Data) -> String {
    let digest = SHA256.hash(data: data)
    return digest.map { String(format: "%02x", $0) }.joined()
}

func jsonString(_ s: String) -> String {
    var out = "\""
    for scalar in s.unicodeScalars {
        switch scalar {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        default:
            if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) }
            else { out.unicodeScalars.append(scalar) }
        }
    }
    out += "\""
    return out
}

func jsonNumber(_ x: Double) -> String {
    if x == x.rounded() && abs(x) < 9007199254740992.0 { return String(Int(x)) }
    return String(format: "%.12g", x)
}

@available(macOS 14.4, *)
func preferredLabel(_ device: MLComputeDevice) -> String {
    switch device {
    case .neuralEngine: return "neuralEngine"
    case .cpu: return "cpu"
    case .gpu: return "gpu"
    @unknown default: return "other"
    }
}

@available(macOS 14.4, *)
func audit() async -> Int32 {
    let args = CommandLine.arguments
    if args.count != 3 {
        FileHandle.standardError.write("usage: independent-computeplan-audit <model.mlmodelc> <operation-table.out>\n".data(using: .utf8)!)
        return 64
    }
    let modelURL = URL(fileURLWithPath: args[1])
    let tableURL = URL(fileURLWithPath: args[2])
    do {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let computePlan = try await MLComputePlan.load(contentsOf: modelURL, configuration: configuration)
        guard case let .program(program) = computePlan.modelStructure else {
            FileHandle.standardError.write("modelStructure is not a program\n".data(using: .utf8)!)
            return 65
        }

        var rows: [OpRow] = []
        var nextOrdinal = 0
        func visitOperations(_ operations: [MLModelStructure.Program.Operation], path: String) {
            for operation in operations {
                nextOrdinal += 1
                let device = computePlan.deviceUsage(for: operation).map { preferredLabel($0.preferred) } ?? "none"
                let weight = computePlan.estimatedCost(of: operation)?.weight ?? 0.0
                let rowPath = path + "/" + operation.operatorName + "#" + String(nextOrdinal)
                rows.append(OpRow(ordinal: nextOrdinal, path: rowPath, operatorName: operation.operatorName, preferredDevice: device, costWeight: weight))
                for (blockIndex, block) in operation.blocks.enumerated() {
                    visitOperations(block.operations, path: rowPath + "/block" + String(blockIndex))
                }
            }
        }
        for functionName in program.functions.keys.sorted() {
            if let function = program.functions[functionName] {
                visitOperations(function.block.operations, path: "function/" + functionName)
            }
        }

        var deviceCounts: [String:Int] = [:]
        var typeCounts: [String:Int] = [:]
        var tableText = "ordinal\tpath\toperator\tpreferredDevice\tcostWeight\n"
        for row in rows {
            deviceCounts[row.preferredDevice, default: 0] += 1
            let typeKey = row.operatorName + "|" + row.preferredDevice
            typeCounts[typeKey, default: 0] += 1
            tableText += "\(row.ordinal)\t\(row.path)\t\(row.operatorName)\t\(row.preferredDevice)\t\(String(format: "%.12g", row.costWeight))\n"
        }
        let tableData = Data(tableText.utf8)
        try tableData.write(to: tableURL, options: .withoutOverwriting)
        let tableSha = sha256Hex(tableData)
        let deviceKeys = deviceCounts.keys.sorted()
        let typeKeys = typeCounts.keys.sorted()
        var out = "{\n"
        out += "  \"schema\": \"macbrains.research.independent-computeplan-audit.v1\",\n"
        out += "  \"modelPath\": \(jsonString(modelURL.path)),\n"
        out += "  \"computeUnits\": \"cpuAndNeuralEngine\",\n"
        out += "  \"totalOperations\": \(rows.count),\n"
        out += "  \"deviceCounts\": {"
        out += deviceKeys.enumerated().map { (i, k) in (i == 0 ? "" : ",") + "\n    \(jsonString(k)): \(deviceCounts[k]!)" }.joined()
        out += "\n  },\n"
        out += "  \"operationTypeDeviceCounts\": {"
        out += typeKeys.enumerated().map { (i, k) in (i == 0 ? "" : ",") + "\n    \(jsonString(k)): \(typeCounts[k]!)" }.joined()
        out += "\n  },\n"
        out += "  \"operationTable\": {\"path\": \(jsonString(tableURL.path)), \"sha256\": \"\(tableSha)\", \"format\": \"ordinal<TAB>path<TAB>operator<TAB>preferredDevice<TAB>costWeight<LF>\"}\n"
        out += "}\n"
        print(out, terminator: "")
        return 0
    } catch {
        FileHandle.standardError.write(("independent compute-plan audit failed: \(error)\n").data(using: .utf8)!)
        return 66
    }
}

if #available(macOS 14.4, *) {
    exit(await audit())
} else {
    FileHandle.standardError.write("needs macOS 14.4+\n".data(using: .utf8)!)
    exit(67)
}
