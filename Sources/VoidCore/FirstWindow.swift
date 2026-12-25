/// What Void shows when it opens.
public enum FirstWindow: Equatable, Sendable {
    case install, welcome, permissions, nothing

    /// `isBack` means that macOS has just restarted Void because Screen Recording was turned on. Setting up then goes on
    /// where it was, also for a copy that isn't installed: "Not now" has already been said to that.
    public static func choose(isInstalled: Bool, isTemporary: Bool, welcomeSeen: Bool, isBack: Bool) -> FirstWindow {
        if isBack { return welcomeSeen ? .permissions : .welcome }
        if !isInstalled, !welcomeSeen || isTemporary { return .install }
        return welcomeSeen ? .nothing : .welcome
    }
}
