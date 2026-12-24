/// Picks a slot for the one-click "Add" button.
public enum SlotChooser {
    /// The slot to offer for the selected recipe, or nil to make the user click a slot themselves.
    /// `taken` holds the slots that already have a recipe waiting to be sent.
    public static func suggestedSlot(in slots: [CameraSlot], taken: Set<Int>) -> Int? {
        // TODO(human): choose which slot to offer. Until then nothing is offered and the user clicks a slot.
        nil
    }
}
