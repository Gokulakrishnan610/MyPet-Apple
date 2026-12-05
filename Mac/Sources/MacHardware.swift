import Foundation
import Metal

/// What this Mac can run, measured the way LM Studio does it: the memory the GPU may use, not just total RAM.
struct MacHardware {
    var modelName = "Mac"
    var chip = "Apple silicon"
    var memory: Int64 = Int64(ProcessInfo.processInfo.physicalMemory)
    var gpuCores = 0
    /// Memory macOS lets the GPU use for models. About two thirds of RAM on Apple silicon.
    var gpuBudget: Int64 = Int64(Double(ProcessInfo.processInfo.physicalMemory) * 0.66)
    var freeDisk: Int64 = 0

    static let current: MacHardware = detect()

    var summary: String {
        let memoryText = ByteCountFormatter.string(fromByteCount: memory, countStyle: .memory)
        return "\(modelName) · \(chip)\(gpuCores > 0 ? " with \(gpuCores)-core GPU" : "") · \(memoryText) memory"
    }

    static func detect() -> MacHardware {
        var mac = MacHardware()
        if let brand = sysctl("machdep.cpu.brand_string"), !brand.isEmpty { mac.chip = brand }
        if let device = MTLCreateSystemDefaultDevice() {
            mac.gpuBudget = Int64(device.recommendedMaxWorkingSetSize)
        }
        if let data = try? NovaTools.shell("/usr/sbin/system_profiler", ["SPHardwareDataType", "SPDisplaysDataType", "-json"], timeout: 8)
            .data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let hardware = (json["SPHardwareDataType"] as? [[String: Any]])?.first {
                mac.modelName = hardware["machine_name"] as? String ?? mac.modelName
            }
            if let display = (json["SPDisplaysDataType"] as? [[String: Any]])?.first,
               let cores = display["sppci_cores"] as? String, let count = Int(cores) {
                mac.gpuCores = count
            }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        mac.freeDisk = (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        return mac
    }

    private static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    /// LM Studio-style verdict for a model download of `bytes`. Labels match what the phones already show.
    func fit(_ bytes: Int64) -> (label: String, note: String) {
        // Weights plus a few-thousand-token context and runtime overhead.
        let need = Double(bytes) * 1.15 + 550_000_000
        let budget = Double(max(gpuBudget, 1))
        let note = "Needs about \(ByteCountFormatter.string(fromByteCount: Int64(need), countStyle: .memory)) of the "
            + ByteCountFormatter.string(fromByteCount: gpuBudget, countStyle: .memory) + " this Mac’s GPU can use"
        switch need / budget {
        case ..<0.6: return ("Fits comfortably", note)
        case ..<0.95: return ("Tight on this Mac", note)
        default: return ("May not fit", note)
        }
    }
}

/// Models worth trying, grouped by what they are good at. Sizes come from Ollama's library when shown.
struct ModelSuggestion: Identifiable, Hashable {
    enum Category: String, CaseIterable {
        case agent = "Agent and everyday tasks"
        case coding = "Coding"
        case vision = "Reading the screen and images"
        case reasoning = "Step-by-step reasoning"
        case tamil = "Tamil"
        case unrestricted = "Unrestricted (fewer refusals)"
    }
    var id: String { name }
    let name: String
    let category: Category
    let why: String

    static let all: [ModelSuggestion] = [
        // Agent
        .init(name: "qwen3:4b-instruct", category: .agent, why: "Best local planner and tool user that fits 8 GB"),
        .init(name: "qwen2.5:3b", category: .agent, why: "Fast, reliable JSON for quick tasks"),
        .init(name: "llama3.2:3b", category: .agent, why: "Good general assistant"),
        .init(name: "phi4-mini", category: .agent, why: "Strong reasoning for its size"),
        .init(name: "qwen2.5:7b", category: .agent, why: "Noticeably smarter; needs 16 GB to run well"),
        .init(name: "llama3.3:70b", category: .agent, why: "Very capable; needs 48+ GB"),
        // Coding
        .init(name: "qwen2.5-coder:1.5b", category: .coding, why: "Quick code completions and small fixes"),
        .init(name: "qwen2.5-coder:3b", category: .coding, why: "Best coding model for 8 GB"),
        .init(name: "qwen2.5-coder:7b", category: .coding, why: "Much better code; tight on 8 GB, good on 16 GB"),
        .init(name: "qwen2.5-coder:14b", category: .coding, why: "Excellent code; needs 16+ GB"),
        .init(name: "qwen2.5-coder:32b", category: .coding, why: "Near Claude-level code; needs 32+ GB"),
        // Vision
        .init(name: "qwen2.5vl:3b", category: .vision, why: "Reads screenshots, buttons and documents"),
        .init(name: "gemma3:4b", category: .vision, why: "Sees images and answers in many languages"),
        .init(name: "moondream:1.8b", category: .vision, why: "Very small image describer"),
        .init(name: "llava:7b", category: .vision, why: "Good vision; needs 16 GB"),
        // Reasoning
        .init(name: "deepseek-r1:1.5b", category: .reasoning, why: "Shows its thinking; slow but careful"),
        .init(name: "qwen3:4b", category: .reasoning, why: "Thinking mode for maths and planning"),
        .init(name: "deepseek-r1:7b", category: .reasoning, why: "Stronger reasoning; needs 16 GB"),
        .init(name: "deepseek-r1:14b", category: .reasoning, why: "Very strong reasoning; needs 16+ GB"),
        // Tamil
        .init(name: "gemma3:1b-it-qat", category: .tamil, why: "Small model with understandable Tamil"),
        .init(name: "gemma3:4b-it-qat", category: .tamil, why: "Better Tamil and English"),
        // Unrestricted — won't refuse legitimate coding, creative and project tasks
        .init(name: "dolphin-phi:2.7b", category: .unrestricted, why: "Small, fast, no refusals for coding and creative work"),
        .init(name: "dolphin-mistral:7b", category: .unrestricted, why: "Strong and unrestricted; needs 16 GB"),
        .init(name: "dolphin-llama3:8b", category: .unrestricted, why: "Very capable with no task refusals; needs 16 GB"),
    ]
}
