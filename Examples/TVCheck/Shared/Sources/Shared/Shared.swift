/// A setting in Package.swift that's only for Apple TVs.
public var isForTV: Bool {
    #if FOR_TV && os(tvOS)
    true
    #else
    false
    #endif
}
