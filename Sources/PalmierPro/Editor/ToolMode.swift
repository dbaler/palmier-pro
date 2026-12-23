/// The active editing tool, named as in Final Cut Pro. Affects timeline click behavior and cursor.
enum ToolMode: CaseIterable {
    /// Selects and moves; the primary storyline is magnetic.
    case select
    /// Edges ripple, both selected edges roll, the clip body slips.
    case trim
    /// Moves and trims leave gaps and overwrite.
    case position
    /// Click to cut clips.
    case blade
    /// Drags a range.
    case range
    /// Click zooms in, Option-click zooms out.
    case zoom
    /// Drags to scroll the timeline.
    case hand
}
