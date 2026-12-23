import SwiftUI

struct ShortcutsPane: View {
    private static let allShortcuts: [ShortcutGroup] = EditorCommand.Group.allCases.map { group in
        ShortcutGroup(title: group.title, shortcuts: EditorCommand.allCases
            .filter { $0.group == group && !$0.chords.isEmpty }
            .map { ($0.chords.map(\.displayString).joined(separator: L10n.string(" or ")), $0.title) })
    } + [
        ShortcutGroup(title: L10n.string("Mouse"), shortcuts: [
            ("⇧ Drag Edge", L10n.string("Ripple Trim off the Primary Storyline")),
            ("⌘ Drag Media", L10n.string("Ripple Insert")),
            ("⌥ Drag", L10n.string("Duplicate Clip")),
            ("⇧ Drag Ruler", L10n.string("Select Range")),
            ("⌥ Scroll", L10n.string("Zoom to Cursor")),
            ("⌘ Scroll", L10n.string("Scroll Horizontally")),
            ("Esc", L10n.string("Deselect & Reset Tool")),
        ]),
    ]

    private static let leftColumn = Array(allShortcuts.prefix(4))
    private static let rightColumn = Array(allShortcuts.dropFirst(4))

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: AppTheme.Spacing.xlXxl) {
                shortcutColumn(groups: Self.leftColumn)
                shortcutColumn(groups: Self.rightColumn)
            }
            .frame(maxWidth: AppTheme.Settings.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, AppTheme.Spacing.xlXxl)
            .padding(.bottom, AppTheme.Spacing.xxl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .scrollEdgeEffectStyle(.soft, for: .top)
    }

    private func shortcutColumn(groups: [ShortcutGroup]) -> some View {
        Grid(
            alignment: .leading,
            horizontalSpacing: AppTheme.Spacing.md,
            verticalSpacing: AppTheme.Spacing.sm
        ) {
            ForEach(Array(groups.enumerated()), id: \.element.title) { index, group in
                if index > 0 {
                    Color.clear
                        .frame(height: AppTheme.Spacing.md)
                        .gridCellColumns(2)
                }

                Text(group.title)
                    .font(.system(size: AppTheme.FontSize.smMd, weight: AppTheme.FontWeight.regular))
                    .foregroundStyle(AppTheme.Text.primaryColor)
                    .gridCellColumns(2)

                ForEach(group.shortcuts, id: \.1) { shortcut, description in
                    GridRow(alignment: .firstTextBaseline) {
                        Text(shortcut)
                            .font(.system(size: AppTheme.FontSize.xs, weight: AppTheme.FontWeight.regular, design: .monospaced))
                            .foregroundStyle(AppTheme.Text.primaryColor)
                            .fixedSize()

                        Text(description)
                            .font(.system(size: AppTheme.FontSize.sm, weight: AppTheme.FontWeight.regular))
                            .foregroundStyle(AppTheme.Text.secondaryColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ShortcutGroup {
    let title: String
    let shortcuts: [(String, String)]
}

#Preview {
    ShortcutsPane()
        .frame(width: AppTheme.Settings.contentMaxWidth, height: AppTheme.Settings.skillDetailMinHeight)
        .background(AppTheme.Background.surfaceColor)
}
