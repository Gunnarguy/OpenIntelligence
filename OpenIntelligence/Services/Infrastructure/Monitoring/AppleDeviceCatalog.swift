//
//  AppleDeviceCatalog.swift
//  OpenIntelligence
//
//  What Apple publishes about each device, and nothing else (5.8).
//
//  Until 5.8 the device screens showed a Neural Engine figure on every device, and Apple publishes one for twelve chips (first counted as seven; five older A-series figures were found on 2026-11-10):
//  the rest (35 for A17 Pro, 38 for A18 Pro, 45 for A19 Pro, 50 for A20 Pro, 18 for M3, 45 for M5, and a formula for
//  chips not yet made) were typed in as estimates or "projections". The same tables named the iPhone 18 Pro Max and
//  the iPhone Air's chips wrongly, called an iPad (A16) an M3 iPad Air, an iPad (10th generation) an M1 iPad Pro and
//  the iPad mini (A20 Pro) an "M7" iPad Pro. This file holds only what can be pointed at: a model's name as Xcode's own
//  device database spells it, the chip Apple's Tech Specs give it, and a Neural Engine figure where Apple stated one.
//

import Foundation

nonisolated enum AppleDeviceCatalog {
    struct Model: Sendable, Equatable {
        /// The model's name as Xcode 27.0's device database spells it.
        let name: String
        /// The chip Apple's Tech Specs or announcement name for the model.
        let chip: String
    }

    /// The model for an identifier such as "iPhone17,2", or nil for one this build does not know.
    ///
    /// Names: Xcode 27.0's `iPhoneOS.platform/usr/standalone/device_traits.db`, column `ProductDescription`, read
    /// 2026-11-10. iPhone19,4 is listed there only as "iPhone" and iPad19,1 and 19,2 are absent; their names come from AppleDB, a
    /// third-party database (the same source the X-Ray uses, 2026-11-10): the iPhone Duo and the iPad mini (A20 Pro).
    /// Chips: Apple's Tech Specs (support.apple.com/docs/iphone, /docs/ipad) and its newsroom announcements, read
    /// 2026-11-10; the iPhone 17e's from apple.com/iphone-17e/specs ("A19 chip").
    static func model(forIdentifier identifier: String) -> Model? {
        models[identifier]
    }

    private static let models: [String: Model] = {
        var table: [String: Model] = [:]
        func add(_ identifiers: [String], _ name: String, _ chip: String) {
            for identifier in identifiers { table[identifier] = Model(name: name, chip: chip) }
        }
        // iPhone (the older models iOS 26 runs on, added after the 5.8 review: they showed "iPhone" with no model name)
        add(["iPhone12,1"], "iPhone 11", "A13 Bionic")
        add(["iPhone12,3"], "iPhone 11 Pro", "A13 Bionic")
        add(["iPhone12,5"], "iPhone 11 Pro Max", "A13 Bionic")
        add(["iPhone12,8"], "iPhone SE (2nd generation)", "A13 Bionic")
        add(["iPhone13,1"], "iPhone 12 mini", "A14 Bionic")
        add(["iPhone13,2"], "iPhone 12", "A14 Bionic")
        add(["iPhone13,3"], "iPhone 12 Pro", "A14 Bionic")
        add(["iPhone13,4"], "iPhone 12 Pro Max", "A14 Bionic")
        add(["iPhone14,2"], "iPhone 13 Pro", "A15 Bionic")
        add(["iPhone14,3"], "iPhone 13 Pro Max", "A15 Bionic")
        add(["iPhone14,4"], "iPhone 13 mini", "A15 Bionic")
        add(["iPhone14,5"], "iPhone 13", "A15 Bionic")
        add(["iPhone14,6"], "iPhone SE (3rd generation)", "A15 Bionic")
        add(["iPhone14,7"], "iPhone 14", "A15 Bionic")
        add(["iPhone14,8"], "iPhone 14 Plus", "A15 Bionic")
        add(["iPhone15,2"], "iPhone 14 Pro", "A16 Bionic")
        add(["iPhone15,3"], "iPhone 14 Pro Max", "A16 Bionic")
        add(["iPhone15,4"], "iPhone 15", "A16 Bionic")
        add(["iPhone15,5"], "iPhone 15 Plus", "A16 Bionic")
        add(["iPhone16,1"], "iPhone 15 Pro", "A17 Pro")
        add(["iPhone16,2"], "iPhone 15 Pro Max", "A17 Pro")
        add(["iPhone17,1"], "iPhone 16 Pro", "A18 Pro")
        add(["iPhone17,2"], "iPhone 16 Pro Max", "A18 Pro")
        add(["iPhone17,3"], "iPhone 16", "A18")
        add(["iPhone17,4"], "iPhone 16 Plus", "A18")
        add(["iPhone17,5"], "iPhone 16e", "A18")
        add(["iPhone18,1"], "iPhone 17 Pro", "A19 Pro")
        add(["iPhone18,2"], "iPhone 17 Pro Max", "A19 Pro")
        add(["iPhone18,3"], "iPhone 17", "A19")
        add(["iPhone18,4"], "iPhone Air", "A19 Pro")
        add(["iPhone18,5"], "iPhone 17e", "A19")
        add(["iPhone19,2"], "iPhone 18 Pro", "A20 Pro")
        add(["iPhone19,3", "iPhone19,7"], "iPhone 18 Pro Max", "A20 Pro")
        add(["iPhone19,4"], "iPhone Duo", "A20 Pro")
        // iPad
        add(["iPad8,1", "iPad8,2", "iPad8,3", "iPad8,4"], "iPad Pro (11-inch)", "A12X Bionic")
        add(["iPad8,5", "iPad8,6", "iPad8,7", "iPad8,8"], "iPad Pro (12.9-inch) (3rd generation)", "A12X Bionic")
        add(["iPad8,9", "iPad8,10"], "iPad Pro (11-inch) (2nd generation)", "A12Z Bionic")
        add(["iPad8,11", "iPad8,12"], "iPad Pro (12.9-inch) (4th generation)", "A12Z Bionic")
        add(["iPad11,1", "iPad11,2"], "iPad mini (5th generation)", "A12 Bionic")
        add(["iPad11,3", "iPad11,4"], "iPad Air (3rd generation)", "A12 Bionic")
        add(["iPad11,6", "iPad11,7"], "iPad (8th generation)", "A12 Bionic")
        add(["iPad12,1", "iPad12,2"], "iPad (9th generation)", "A13 Bionic")
        add(["iPad13,1", "iPad13,2"], "iPad Air (4th generation)", "A14 Bionic")
        add(["iPad13,4", "iPad13,5", "iPad13,6", "iPad13,7"], "iPad Pro (11-inch) (3rd generation)", "M1")
        add(["iPad13,8", "iPad13,9", "iPad13,10", "iPad13,11"], "iPad Pro (12.9-inch) (5th generation)", "M1")
        add(["iPad13,16", "iPad13,17"], "iPad Air (5th generation)", "M1")
        add(["iPad13,18", "iPad13,19"], "iPad (10th generation)", "A14 Bionic")
        add(["iPad14,1", "iPad14,2"], "iPad mini (6th generation)", "A15 Bionic")
        add(["iPad14,3", "iPad14,4"], "iPad Pro (11-inch) (4th generation)", "M2")
        add(["iPad14,5", "iPad14,6"], "iPad Pro (12.9-inch) (6th generation)", "M2")
        add(["iPad14,8", "iPad14,9"], "iPad Air 11-inch (M2)", "M2")
        add(["iPad14,10", "iPad14,11"], "iPad Air 13-inch (M2)", "M2")
        add(["iPad15,3", "iPad15,4"], "iPad Air 11-inch (M3)", "M3")
        add(["iPad15,5", "iPad15,6"], "iPad Air 13-inch (M3)", "M3")
        add(["iPad15,7", "iPad15,8"], "iPad (A16)", "A16")
        add(["iPad16,1", "iPad16,2"], "iPad mini (A17 Pro)", "A17 Pro")
        add(["iPad16,3", "iPad16,4"], "iPad Pro 11-inch (M4)", "M4")
        add(["iPad16,5", "iPad16,6"], "iPad Pro 13-inch (M4)", "M4")
        add(["iPad16,8", "iPad16,9"], "iPad Air 11-inch (M4)", "M4")
        add(["iPad16,10", "iPad16,11"], "iPad Air 13-inch (M4)", "M4")
        add(["iPad17,1", "iPad17,2"], "iPad Pro 11-inch (M5)", "M5")
        add(["iPad17,3", "iPad17,4"], "iPad Pro 13-inch (M5)", "M5")
        add(["iPad19,1", "iPad19,2"], "iPad mini (A20 Pro)", "A20 Pro")
        // Mac (added 2026-11-17: until then no Mac row existed, so a Mac never showed its model's name). Names and
        // identifiers from Apple's "Identify your MacBook Air / MacBook Pro / iMac / Mac mini / Mac Studio / Mac Pro"
        // pages and Tech Specs, read 2026-11-17; Mac17,5 (MacBook Neo) is from everymac, a third-party source, because no
        // Apple page lists it. Where one identifier covers two chips, the row names both: a Mac's chip is read live
        // (`machdep.cpu.brand_string`), so this column is never what the screens show for a Mac.
        add(["MacBookAir10,1"], "MacBook Air (M1, 2020)", "M1")
        add(["MacBookPro17,1"], "MacBook Pro (13-inch, M1, 2020)", "M1")
        add(["Macmini9,1"], "Mac mini (M1, 2020)", "M1")
        add(["iMac21,1"], "iMac (24-inch, M1, 2021, Four ports)", "M1")
        add(["iMac21,2"], "iMac (24-inch, M1, 2021, Two ports)", "M1")
        add(["MacBookPro18,3", "MacBookPro18,4"], "MacBook Pro (14-inch, 2021)", "M1 Pro or M1 Max")
        add(["MacBookPro18,1", "MacBookPro18,2"], "MacBook Pro (16-inch, 2021)", "M1 Pro or M1 Max")
        add(["Mac13,1"], "Mac Studio (2022, M1 Max)", "M1 Max")
        add(["Mac13,2"], "Mac Studio (2022, M1 Ultra)", "M1 Ultra")
        add(["Mac14,2"], "MacBook Air (M2, 2022)", "M2")
        add(["Mac14,7"], "MacBook Pro (13-inch, M2, 2022)", "M2")
        add(["Mac14,15"], "MacBook Air (15-inch, M2, 2023)", "M2")
        add(["Mac14,3"], "Mac mini (2023, M2)", "M2")
        add(["Mac14,12"], "Mac mini (2023, M2 Pro)", "M2 Pro")
        add(["Mac14,5", "Mac14,9"], "MacBook Pro (14-inch, 2023)", "M2 Pro or M2 Max")
        add(["Mac14,6", "Mac14,10"], "MacBook Pro (16-inch, 2023)", "M2 Pro or M2 Max")
        add(["Mac14,13"], "Mac Studio (2023, M2 Max)", "M2 Max")
        add(["Mac14,14"], "Mac Studio (2023, M2 Ultra)", "M2 Ultra")
        add(["Mac14,8"], "Mac Pro (2023)", "M2 Ultra")
        add(["Mac15,3"], "MacBook Pro (14-inch, M3, Nov 2023)", "M3")
        add(["Mac15,4"], "iMac (24-inch, 2023, Two ports)", "M3")
        add(["Mac15,5"], "iMac (24-inch, 2023, Four ports)", "M3")
        add(["Mac15,6", "Mac15,8", "Mac15,10"], "MacBook Pro (14-inch, M3 Pro or M3 Max, Nov 2023)", "M3 Pro or M3 Max")
        add(["Mac15,7", "Mac15,9", "Mac15,11"], "MacBook Pro (16-inch, Nov 2023)", "M3 Pro or M3 Max")
        add(["Mac15,12"], "MacBook Air (13-inch, M3, 2024)", "M3")
        add(["Mac15,13"], "MacBook Air (15-inch, M3, 2024)", "M3")
        add(["Mac15,14"], "Mac Studio (2025, M3 Ultra)", "M3 Ultra")
        add(["Mac16,1"], "MacBook Pro (14-inch, M4, 2024)", "M4")
        add(["Mac16,2"], "iMac (24-inch, 2024, Two ports)", "M4")
        add(["Mac16,3"], "iMac (24-inch, 2024, Four ports)", "M4")
        add(["Mac16,6", "Mac16,8"], "MacBook Pro (14-inch, M4 Pro or M4 Max, 2024)", "M4 Pro or M4 Max")
        add(["Mac16,5", "Mac16,7"], "MacBook Pro (16-inch, 2024)", "M4 Pro or M4 Max")
        add(["Mac16,9"], "Mac Studio (2025, M4 Max)", "M4 Max")
        add(["Mac16,10", "Mac16,11"], "Mac mini (2024)", "M4 or M4 Pro")
        add(["Mac16,12"], "MacBook Air (13-inch, M4, 2025)", "M4")
        add(["Mac16,13"], "MacBook Air (15-inch, M4, 2025)", "M4")
        add(["Mac17,2"], "MacBook Pro (14-inch, M5, 2025)", "M5")
        add(["Mac17,3"], "MacBook Air (13-inch, M5, 2026)", "M5")
        add(["Mac17,4"], "MacBook Air (15-inch, M5, 2026)", "M5")
        add(["Mac17,5"], "MacBook Neo (13-inch, 2026)", "A18 Pro")
        add(["Mac17,7", "Mac17,9"], "MacBook Pro (14-inch, M5 Pro or M5 Max, 2026)", "M5 Pro or M5 Max")
        add(["Mac17,6", "Mac17,8"], "MacBook Pro (16-inch, M5 Pro or M5 Max, 2026)", "M5 Pro or M5 Max")
        add(["Mac17,11", "Mac17,13"], "MacBook Pro (14-inch PROLED XDR, M5 Pro or M5 Max, 2026)", "M5 Pro or M5 Max")
        add(["Mac17,10", "Mac17,12"], "MacBook Pro (16-inch PROLED XDR, M5 Pro or M5 Max, 2026)", "M5 Pro or M5 Max")
        add(["Mac17,14"], "Mac Studio (2026, M5 Max)", "M5 Max")
        add(["Mac17,15"], "Mac Studio (2026, M5 Ultra)", "M5 Ultra")
        add(["Mac17,16"], "Mac mini (M5 Pro, 2026)", "M5 Pro")
        add(["Mac18,1"], "MacBook Pro (14-inch, M6, 2026)", "M6")
        add(["Mac18,2"], "iMac (24-inch, M6, 2026)", "M6")
        add(["Mac18,5"], "Mac mini (M6, 2026)", "M6")
        return table
    }()

    /// Apple's own Neural Engine figure for a chip, in trillions of operations per second, and the words Apple used,
    /// or nil where Apple published none. Read on Apple's newsroom pages, 2026-11-10: A14 "up to 11 trillion operations
    /// per second" (iPad Air, 2020/09), A12 and A12X "up to 5 trillion" (iPhone XS 2018/09, iPad Pro 2018/10), A15 "15.8 trillion" (iPhone 13 Pro, 2021/09), A16 "nearly 17 trillion" (iPhone
    /// 14 Pro, 2022/09), M1 "11 trillion" (2020/11), M1 Ultra "22 trillion" (2022/03), M2 "15.8 trillion" (2022/06), M2
    /// Pro and M2 Max "15.8 trillion" (2023/01), M2 Ultra "31.6 trillion" (2023/06), M4 "38 trillion" (2024/05). The A17
    /// Pro, A18 and A18 Pro announcements give none (they say "up to 2x faster" and "faster"), nor does the A13's (it names the
    /// CPU's accelerators) or the A12Z's, nor does any A19, A20, M3
    /// or M5 page, so those return nil and the screens say Apple publishes none. The Metal name drops "Bionic", so both
    /// spellings are listed.
    static func neuralEngineFigure(forChip chip: String) -> (value: Double, text: String)? {
        switch chip {
        case "A12", "A12 Bionic", "A12X", "A12X Bionic": return (5, "5")
        case "A14", "A14 Bionic": return (11, "11")
        case "A15", "A15 Bionic": return (15.8, "15.8")
        case "A16", "A16 Bionic": return (17, "nearly 17")
        case "M1": return (11, "11")
        case "M1 Ultra": return (22, "22")
        case "M2", "M2 Pro", "M2 Max": return (15.8, "15.8")
        case "M2 Ultra": return (31.6, "31.6")
        case "M4": return (38, "38")
        default: return nil
        }
    }

    static func neuralEngineTOPS(forChip chip: String) -> Double? { neuralEngineFigure(forChip: chip)?.value }

    /// The Neural Engine's cores as Apple's spec pages state them, read 2026-11-16: "16-core" for the A17 Pro, A18,
    /// A18 Pro (MacBook Neo), A19, A19 Pro (iPhone 17, iPhone Air) and every M1 to M5 chip short of Ultra (MacBook Air,
    /// iPad Pro, iPad Air, Mac mini M5 Pro, MacBook Pro M5 Pro and Max); "32-core" for the Ultra chips (Mac Studio M5
    /// Ultra; M1, M2 and M3 Ultra); "Dual 16-core" for the M6 (MacBook Pro, iMac) and the A20 Pro in the iPhone 18 Pro
    /// and iPhone Duo, while the A20 Pro iPad mini has it only with 512 GB of storage ("16-core" otherwise). Every
    /// Apple Intelligence chip has a Neural Engine Apple describes this way, unlike TOPS, which Apple gives for few
    /// (`neuralEngineFigure`). Nil for a chip name this build cannot place. For the A20 Pro iPad mini, `iPadMiniStorageGB` is
    /// its storage, which decides between the two.
    static func neuralEngineCores(forChip chip: String, iPadMiniStorageGB: Int? = nil) -> String? {
        if chip.contains("Ultra") { return "32 cores" }
        if chip == "M6" { return "2 × 16 cores" }
        if chip.hasPrefix("A20 Pro") {
            guard let storage = iPadMiniStorageGB else { return "2 × 16 cores" }
            return storage >= 400 ? "2 × 16 cores" : "16 cores"
        }
        let known = ["A17 Pro", "A18", "A18 Pro", "A19", "A19 Pro", "M1", "M2", "M3", "M4", "M5"]
        if known.contains(where: { chip == $0 || chip.hasPrefix($0 + " ") }) { return "16 cores" }
        return nil
    }

    /// "38" or "15.8": the figure as a number.
    static func topsDescription(_ tops: Double) -> String {
        tops == tops.rounded() ? String(Int(tops)) : String(format: "%.1f", tops)
    }

    /// The chip name inside a Metal device name: "Apple A18 Pro GPU" (the owner's iPhone 16 Pro Max, its trace
    /// 2026-11-07) gives "A18 Pro", and "Apple M3 Pro" (an M3 Pro Mac) gives "M3 Pro". Nil for a name that does not
    /// start with "Apple ", so a renamed or virtual device falls back to the table.
    static func chipName(fromMetalDeviceName name: String) -> String? {
        guard name.hasPrefix("Apple ") else { return nil }
        var chip = String(name.dropFirst("Apple ".count))
        if chip.hasSuffix(" GPU") { chip = String(chip.dropLast(" GPU".count)) }
        chip = chip.trimmingCharacters(in: .whitespaces)
        guard let first = chip.first, first == "A" || first == "M", chip.count >= 2 else { return nil }
        return chip
    }

    /// Memory as the system reports it, to a tenth of a gigabyte (a value within 0.05 of a whole number shows as whole):
    /// Apple publishes no RAM for any iPhone, and
    /// `ProcessInfo.physicalMemory` reads about 7.5 GB on the owner's iPhone 16 Pro Max (2026-11-10), so a whole
    /// number would be a figure the device did not report. "18 GB" for 18.0, "7.5 GB" for 7.47.
    static func memoryDescription(gigabytes: Double) -> String {
        let tenths = (gigabytes * 10).rounded() / 10
        return tenths == tenths.rounded() ? "\(Int(tenths)) GB" : String(format: "%.1f GB", tenths)
    }
}
