import SwiftUI
import AppKit

/// 只看当前列表或分栏的相邻显示行。排序、折叠和隐藏文件都会改变相邻关系。
struct BrowserRowSelection: View {
    let joinsPrevious: Bool
    let joinsNext: Bool

    init<Rows: RandomAccessCollection>(at index: Int, in rows: Rows,
                                      isSelected: (Rows.Element.ID) -> Bool)
        where Rows.Index == Int, Rows.Element: Identifiable {
        joinsPrevious = index > rows.startIndex && isSelected(rows[index - 1].id)
        joinsNext = index + 1 < rows.endIndex && isSelected(rows[index + 1].id)
    }

    var body: some View {
        let top: CGFloat = joinsPrevious ? 0 : 8
        let bottom: CGFloat = joinsNext ? 0 : 8
        UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                               bottomTrailingRadius: bottom, topTrailingRadius: top,
                               style: .continuous)
            .fill(Color(nsColor: .selectedContentBackgroundColor))
            .overlay(alignment: .bottom) {
                if joinsNext {
                    Color.white.opacity(0.14).frame(height: 1).padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, 4)
    }
}
