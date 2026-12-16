//
//  Row.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/7.
//

/// One render in the list.
struct Row: View {
    let pass: InspectedPass
    let scene: ElementId
    let index: Int?
    let chosen: Bool

    
    /// The built content.
    public var body: some View { AnyView(content) }


    
    private var content: any View {
        let mine = pass.entries.filter { $0.scene == scene }
        let built = mine.filter { if case .built = $0.outcome { return true } else { return false } }.count
        let carried = mine.filter { $0.outcome == .carried }.count
        let swift = Look.micros(mine.first { $0.depth == 0 }?.micros ?? pass.describe)
        let host = pass.host.map { host in
            Look.micros(Look.scene(host, at: index) ?? host.apply)
        } ?? "…"

        return VStack(spacing: 1) {
            Text("#\(pass.number)  \(Look.road(pass.road))  "
                + (pass.causes.isEmpty ? "" : "for " + pass.causes.joined(separator: ", ")))
                .fontSize(12)
                .fontAttributes(.bold)
                .foregroundStyle(Look.ink)
                .lineBreak(.tailTruncation)

            Text("Swift \(swift) · host \(host) · \(built) built · \(carried) carried")
                .fontSize(11)
                .foregroundStyle(Look.subtle)
                .lineBreak(.tailTruncation)
        }
        .contentPadding(8, 4)
        .background(chosen ? Look.chosen : .transparent)
    }
}
