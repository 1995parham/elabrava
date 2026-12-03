/// The window's translucency, from `[window] opacity` and `[window] blur`:
/// only the background lets through what is under the window.
extension Settings {
    /// Whether the window's background lets through what is under it.
    public var translucent: Bool { opacity < 1 }

    /// Whether the window blurs what is under it: only a translucent
    /// background shows the blur.
    public var blursBehind: Bool { blur && translucent }
}
