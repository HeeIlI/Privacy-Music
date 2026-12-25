import SwiftUI

/// The full-screen player's vertical rhythm (J11.4): the cover takes what the controls leave, and what is
/// left over goes into the gaps, so there are no empty bands. Pure numbers, so it can be tested.
enum PlayerColumn {
    static let top: CGFloat = 4
    /// header–cover, cover–title, title–timeline, timeline–transport, transport–bottom row, bottom row–edge.
    /// The title sits between the cover and the timeline at one visual distance (measured on the CI frames: 2 pt more
    /// air over its text than under it, inside the row).
    static let gaps: [CGFloat] = [16, 16, 18, 16, 28, 8]
    static let minCover: CGFloat = 120

    struct Heights: Equatable {
        var header, title, timeline, transport, bottom: CGFloat
    }

    struct Frames: Equatable {
        var cover: CGFloat
        var header, media, title, timeline, transport, bottom: CGFloat
        var used: [CGFloat]
    }

    static func frames(size: CGSize, heights: Heights) -> Frames {
        let width = max(0, size.width - 2 * PD.playerMargin)
        let fixed = top + heights.header + heights.title + heights.timeline + heights.transport + heights.bottom
            + gaps.reduce(0, +)
        let room = max(0, size.height - fixed)
        let cover = min(width, room)
        var spare = room - cover
        var used = gaps
        // The title's two gaps grow alike and only a little: the rest goes above the cover and under the bottom
        // row, so the timeline, the transport and the bottom row stay one block, 16 and 28 pt apart (F35.8).
        let inner = min(8, spare / 2)
        used[1] += inner
        used[2] += inner
        spare -= 2 * inner
        used[0] += spare * 2 / 3
        used[5] += spare / 3
        let header = top
        let media = header + heights.header + used[0]
        let title = media + cover + used[1]
        let timeline = title + heights.title + used[2]
        let transport = timeline + heights.timeline + used[3]
        let bottom = transport + heights.transport + used[4]
        return Frames(cover: cover, header: header, media: media, title: title, timeline: timeline,
                      transport: transport, bottom: bottom, used: used)
    }
}

/// Children in order: header, media (cover or panel), title, timeline, transport, bottom row.
/// The timeline and everything below it stand at the same place with the cover and with a panel (J11.5).
struct PlayerColumnLayout: Layout {
    var panel: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 6 else { return }
        let width = max(0, bounds.width - 2 * PD.playerMargin)
        let offered = ProposedViewSize(width: width, height: nil)
        func height(_ index: Int) -> CGFloat { subviews[index].sizeThatFits(offered).height }
        let frames = PlayerColumn.frames(size: bounds.size, heights: .init(
            header: height(0), title: height(2), timeline: height(3), transport: height(4), bottom: height(5)))
        func place(_ index: Int, _ y: CGFloat) {
            subviews[index].place(at: CGPoint(x: bounds.midX, y: bounds.minY + y), anchor: .top, proposal: offered)
        }
        place(0, frames.header)
        let mediaTop = panel ? PlayerColumn.top : frames.media
        let mediaHeight = panel ? max(0, frames.timeline - PD.section + 4 - mediaTop) : frames.cover
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.minY + mediaTop), anchor: .top,
                          proposal: ProposedViewSize(width: bounds.width, height: mediaHeight))
        place(2, frames.title)
        place(3, frames.timeline)
        place(4, frames.transport)
        place(5, frames.bottom)
    }
}
