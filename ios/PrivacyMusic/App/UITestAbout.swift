#if DEBUG
import SwiftUI

/// UI tests only: «Про виконавця» without the network. An opened address is shown instead of leaving the app.
struct UITestAbout: View {
    @State private var opened = ""

    private var header: PageHeader {
        var header = PageHeader(title: "Шугар", kind: .artist)
        header.subtitle = "215 тис. підписників"
        header.secondSubtitle = "4,2 млн слухачів на місяць"
        header.description = "Олег Шкарпета, відомий під сценічним іменем Шугар, — це український співак, автор пісень "
            + "та блогер. Він став культовою фігурою на українській музичній сцені. Його стиль — це сатира, яка "
            + "з’єднує гумор і серйозність. Шугар не боїться торкатися болючих тем.\n"
            + "Концерти тут https://www.youtube.com/@shugar-concert"
        return header
    }

    private var photo: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PD.section) {
                ArtistAboutSection(header: header, localRank: 87, ready: photo)
                Text(verbatim: opened).font(.footnote).accessibilityIdentifier("uitest.opened")
                    .padding(.horizontal, PD.margin)
            }
            .padding(.top, PD.section)
        }
        .environment(\.openURL, OpenURLAction { url in
            opened = url.absoluteString
            return .handled
        })
    }
}
#endif
