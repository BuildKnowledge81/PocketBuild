import Foundation
import ImporterBase

/// How the attributes of interface elements become the values that UIKit reads.
enum InterfaceViews {
    enum Rule {
        /// Stored when the attribute is "YES", or when it's "NO".
        case on(String), off(String, stored: Bool)
        case int(String), float(String), double(String), text(String)
        case choice(String, [String: Int], skipping: Int?)
        /// Set by property name when the screen opens, for settings whose stored form isn't known.
        case property(String), propertyChoice(String, [String: Int])
        /// Handled elsewhere, or with no effect in the finished app.
        case ignored
    }

    static let classes = [
        "view": "UIView", "containerView": "UIView", "control": "UIControl", "label": "UILabel", "button": "UIButton", "imageView": "UIImageView",
        "textField": "UITextField", "textView": "UITextView", "switch": "UISwitch", "slider": "UISlider", "stepper": "UIStepper",
        "segmentedControl": "UISegmentedControl", "progressView": "UIProgressView", "activityIndicatorView": "UIActivityIndicatorView",
        "pageControl": "UIPageControl", "datePicker": "UIDatePicker", "pickerView": "UIPickerView", "scrollView": "UIScrollView", "stackView": "UIStackView",
        "tableView": "UITableView", "tableViewCell": "UITableViewCell", "collectionView": "UICollectionView", "collectionViewCell": "UICollectionViewCell",
        "collectionReusableView": "UICollectionReusableView", "collectionViewCellContentView": "UIView", "visualEffectView": "UIVisualEffectView",
        "navigationBar": "UINavigationBar", "toolbar": "UIToolbar", "tabBar": "UITabBar", "searchBar": "UISearchBar", "refreshControl": "UIRefreshControl",
        "mapView": "MKMapView", "wkWebView": "WKWebView", "arscnView": "ARSCNView", "sceneKitView": "SCNView", "skView": "SKView", "mtkView": "MTKView",
        "glkView": "GLKView", "colorWell": "UIColorWell", "window": "UIWindow",
    ]
    static let controls: Set<String> = ["UIControl", "UIButton", "UITextField", "UISwitch", "UISlider", "UIStepper", "UISegmentedControl", "UIPageControl", "UIDatePicker", "UIRefreshControl", "UIColorWell"]

    static let ignored: Set<String> = [
        "id", "key", "userLabel", "customClass", "customModule", "customModuleProvider", "sceneMemberID", "fixedFrame", "misplaced", "ambiguous", "verifyAmbiguity",
        "translatesAutoresizingMaskIntoConstraints", "placeholderIntrinsicWidth", "placeholderIntrinsicHeight", "simulatedAppContext", "opaque", "contentMode",
        "horizontalHuggingPriority", "verticalHuggingPriority", "horizontalCompressionResistancePriority", "verticalCompressionResistancePriority", "reversesTitleShadowWhenHighlighted",
        "preservesSuperviewLayoutMargins", "autoresizesSubviews", "colorLabel", "propertyAccessControl", "hasAttributedTitle", "usesAttributedText", "springLoaded",
        "canvasLocation", "appearanceType", "toolTip",
    ]
    static let view: [String: Rule] = [
        "clipsSubviews": .on("UIClipsToBounds"), "userInteractionEnabled": .off("UIUserInteractionDisabled", stored: true), "multipleTouchEnabled": .on("UIMultipleTouchEnabled"),
        "hidden": .on("UIHidden"), "alpha": .float("UIAlpha"), "tag": .int("UITag"), "clearsContextBeforeDrawing": .off("UIClearsContextBeforeDrawing", stored: false),
        "restorationIdentifier": .text("UIRestorationIdentifier"), "insetsLayoutMarginsFromSafeArea": .choice("UIViewInsetsLayoutMarginsFromSafeArea", ["NO": 0, "YES": 1], skipping: nil),
        "layoutMarginsFollowReadableWidth": .on("UIViewLayoutMarginsFollowReadableWidth"),
        "semanticContentAttribute": .choice("UIViewSemanticContentAttribute", ["playback": 1, "spatial": 2, "forceLeftToRight": 3, "forceRightToLeft": 4], skipping: 0),
    ]
    static let control: [String: Rule] = [
        "enabled": .off("UIDisabled", stored: true), "selected": .property("selected"), "highlighted": .property("highlighted"),
        "contentHorizontalAlignment": .choice("UIContentHorizontalAlignment", InterfaceNames.horizontal, skipping: 0),
        "contentVerticalAlignment": .choice("UIContentVerticalAlignment", InterfaceNames.vertical, skipping: 0),
        "showsMenuAsPrimaryAction": .on("UIContextMenuIsPrimary"),
    ]
    static let scroll: [String: Rule] = [
        "bouncesZoom": .ignored, "bounces": .off("UIBounceEnabled", stored: false), "alwaysBounceVertical": .on("UIAlwaysBounceVertical"), "alwaysBounceHorizontal": .on("UIAlwaysBounceHorizontal"),
        "pagingEnabled": .property("pagingEnabled"), "scrollEnabled": .off("UIScrollDisabled", stored: true), "directionalLockEnabled": .property("directionalLockEnabled"),
        "showsHorizontalScrollIndicator": .off("UIShowsHorizontalScrollIndicator", stored: false), "showsVerticalScrollIndicator": .off("UIShowsVerticalScrollIndicator", stored: false),
        "delaysContentTouches": .property("delaysContentTouches"), "canCancelContentTouches": .property("canCancelContentTouches"),
        "minimumZoomScale": .property("minimumZoomScale"), "maximumZoomScale": .property("maximumZoomScale"),
        "indicatorStyle": .choice("UIIndicatorStyle", ["default": 0, "black": 1, "white": 2], skipping: 0),
        "keyboardDismissMode": .choice("UIKeyboardDismissMode", ["none": 0, "onDrag": 1, "interactive": 2, "onDragWithAccessory": 3, "interactiveWithAccessory": 4], skipping: 0),
        "contentInsetAdjustmentBehavior": .ignored,
    ]
    static let textInput: [String: Rule] = [
        "autocapitalizationType": .choice("UIAutocapitalizationType", ["none": 0, "words": 1, "sentences": 2, "allCharacters": 3], skipping: nil),
        "autocorrectionType": .choice("UIAutocorrectionType", InterfaceNames.yesNo, skipping: 0), "spellCheckingType": .choice("UISpellCheckingType", InterfaceNames.yesNo, skipping: 0),
        "smartDashesType": .choice("UITextSmartDashesType", InterfaceNames.yesNo, skipping: 0), "smartQuotesType": .choice("UITextSmartQuotesType", InterfaceNames.yesNo, skipping: 0),
        "smartInsertDeleteType": .choice("UITextSmartInsertDeleteType", InterfaceNames.yesNo, skipping: 0), "inlinePredictionType": .choice("UITextInlinePredictionType", InterfaceNames.yesNo, skipping: 0),
        "keyboardType": .choice("UIKeyboardType", InterfaceNames.keyboard, skipping: 0), "returnKeyType": .choice("UIReturnKeyType", InterfaceNames.returnKey, skipping: 0),
        "keyboardAppearance": .propertyChoice("keyboardAppearance", ["default": 0, "alert": 1, "dark": 1, "light": 2]),
        "enablesReturnKeyAutomatically": .on("UIEnablesReturnKeyAutomatically"), "secureTextEntry": .on("UISecureTextEntry"), "textContentType": .text("UITextContentType"),
    ]
    private static let alignment: [String: Rule] = ["textAlignment": .ignored, "text": .ignored, "adjustsFontForContentSizeCategory": .on("UIAdjustsFontForContentSizeCategory")]

    static let rules: [String: [String: Rule]] = [
        "label": alignment.merging([
            "lineBreakMode": .choice("UILineBreakMode", InterfaceNames.lineBreak, skipping: 4), "numberOfLines": .choice("UINumberOfLines", [:], skipping: 1),
            "adjustsFontSizeToFit": .ignored, "minimumFontSize": .ignored, "minimumScaleFactor": .ignored,
            "baselineAdjustment": .choice("UIBaselineAdjustment", ["alignBaselines": 0, "alignCenters": 1, "none": 2], skipping: 0),
            "preferredMaxLayoutWidth": .ignored, "adjustsLetterSpacingToFitWidth": .property("allowsDefaultTighteningForTruncation"), "highlighted": .property("highlighted"),
            "enabled": .property("enabled"), "showsExpansionTextWhenTruncated": .property("showsExpansionTextWhenTruncated"),
        ], uniquingKeysWith: { $1 }),
        "button": ["buttonType": .ignored, "lineBreakMode": .ignored, "adjustsImageWhenHighlighted": .ignored, "adjustsImageWhenDisabled": .ignored, "showsTouchWhenHighlighted": .property("showsTouchWhenHighlighted"),
                   "changesSelectionAsPrimaryAction": .on("UIButtonChangesSelectionAsPrimaryAction"), "pointerInteraction": .on("UIPointerInteractionEnabled"),
                   "adjustsImageSizeForAccessibilityContentSizeCategory": .property("adjustsImageSizeForAccessibilityContentSizeCategory"), "role": .propertyChoice("role", ["normal": 0, "primary": 1, "cancel": 2, "destructive": 3])],
        "imageView": ["image": .ignored, "highlightedImage": .ignored, "catalog": .ignored, "highlighted": .property("highlighted"),
                      "adjustsImageSizeForAccessibilityContentSizeCategory": .property("adjustsImageSizeForAccessibilityContentSizeCategory"), "adjustsImageWhenAncestorFocused": .ignored],
        "textField": alignment.merging([
            "borderStyle": .choice("UIBorderStyle", ["none": 0, "line": 1, "bezel": 2, "roundedRect": 3], skipping: 0), "placeholder": .ignored, "minimumFontSize": .float("UIMinimumFontSize"),
            "adjustsFontSizeToFit": .ignored, "clearsOnBeginEditing": .property("clearsOnBeginEditing"),
            "clearButtonMode": .choice("UIClearButtonMode", ["never": 0, "whileEditing": 1, "unlessEditing": 2, "always": 3], skipping: 0),
        ], uniquingKeysWith: { $1 }),
        "textView": alignment.merging(["editable": .off("UIEditable", stored: false), "selectable": .off("UISelectable", stored: false), "allowsEditingTextAttributes": .property("allowsEditingTextAttributes"),
                                       "clearsOnInsertion": .property("clearsOnInsertion"), "findInteractionEnabled": .property("findInteractionEnabled")], uniquingKeysWith: { $1 }),
        "switch": ["on": .on("UISwitchOn"), "title": .property("title")],
        "slider": ["value": .float("UIValue"), "minValue": .float("UIMinValue"), "maxValue": .float("UIMaxValue"), "continuous": .property("continuous"), "minimumValueImage": .ignored, "maximumValueImage": .ignored],
        "stepper": ["value": .double("UIValue"), "minimumValue": .double("UIMinimumValue"), "maximumValue": .double("UIMaximumValue"), "stepValue": .property("stepValue"),
                    "autorepeat": .property("autorepeat"), "wraps": .property("wraps"), "continuous": .property("continuous")],
        "segmentedControl": ["segmentControlStyle": .ignored, "selectedSegmentIndex": .int("UISelectedSegmentIndex"), "momentary": .on("UIMomentary"), "apportionsSegmentWidthsByContent": .on("UIUseProportionalWidthSegments")],
        "progressView": ["progress": .float("UIProgress"), "progressViewStyle": .choice("UIProgressViewStyle", ["default": 0, "bar": 1], skipping: 0)],
        "activityIndicatorView": ["style": .ignored, "animating": .on("UIAnimating"), "hidesWhenStopped": .ignored],
        "pageControl": ["numberOfPages": .property("numberOfPages"), "currentPage": .property("currentPage"), "hidesForSinglePage": .property("hidesForSinglePage"), "defersCurrentPageDisplay": .ignored],
        "datePicker": ["datePickerMode": .propertyChoice("datePickerMode", ["time": 0, "date": 1, "dateAndTime": 2, "countDownTimer": 3, "yearAndMonth": 4]), "minuteInterval": .property("minuteInterval"),
                       "style": .propertyChoice("preferredDatePickerStyle", ["automatic": 0, "wheels": 1, "compact": 2, "inline": 3]), "useCurrentDate": .ignored, "countDownDuration": .property("countDownDuration")],
        "pickerView": ["showsSelectionIndicator": .ignored],
        "scrollView": [:],
        "stackView": ["axis": .ignored, "distribution": .ignored, "alignment": .ignored, "spacing": .ignored, "spacingType": .ignored, "baselineRelativeArrangement": .ignored, "layoutMarginsRelativeArrangement": .ignored],
        "tableView": ["dataMode": .ignored, "style": .ignored, "separatorStyle": .ignored, "rowHeight": .ignored, "sectionHeaderHeight": .ignored, "sectionFooterHeight": .ignored, "estimatedRowHeight": .ignored,
                      "estimatedSectionHeaderHeight": .ignored, "estimatedSectionFooterHeight": .ignored, "allowsSelection": .off("UIAllowsSelection", stored: false), "allowsSelectionDuringEditing": .property("allowsSelectionDuringEditing"),
                      "allowsMultipleSelection": .property("allowsMultipleSelection"), "allowsMultipleSelectionDuringEditing": .property("allowsMultipleSelectionDuringEditing"), "contentViewInsetsToSafeArea": .ignored,
                      "sectionIndexMinimumDisplayRowCount": .property("sectionIndexMinimumDisplayRowCount"), "cellLayoutMarginsFollowReadableWidth": .on("UICellLayoutMarginsFollowReadableWidth"), "separatorInsetReference": .ignored],
        "tableViewCell": ["style": .ignored, "textLabel": .ignored, "detailTextLabel": .ignored, "imageView": .ignored, "rowHeight": .ignored, "reuseIdentifier": .text("UIReuseIdentifier"),
                          "indentationWidth": .float("UIIndentationWidth"), "indentationLevel": .property("indentationLevel"), "shouldIndentWhileEditing": .property("shouldIndentWhileEditing"),
                          "selectionStyle": .choice("UISelectionStyle", ["none": 0, "blue": 1, "gray": 2, "default": 3], skipping: 3), "hidesAccessoryWhenEditing": .ignored,
                          "accessoryType": .choice("UIAccessoryType", ["none": 0, "disclosureIndicator": 1, "detailDisclosureButton": 2, "checkmark": 3, "detailButton": 4], skipping: 0),
                          "editingAccessoryType": .propertyChoice("editingAccessoryType", ["none": 0, "disclosureIndicator": 1, "detailDisclosureButton": 2, "checkmark": 3, "detailButton": 4]),
                          "showsReorderControl": .property("showsReorderControl"), "focusStyle": .ignored],
        "tableViewCellContentView": ["tableViewCell": .ignored],
        "collectionView": ["dataMode": .ignored, "prefetchingEnabled": .ignored, "allowsSelection": .property("allowsSelection"), "allowsMultipleSelection": .property("allowsMultipleSelection")],
        "collectionViewCell": ["reuseIdentifier": .text("UIReuseIdentifier")], "collectionReusableView": ["reuseIdentifier": .text("UIReuseIdentifier")],
        "navigationBar": ["barStyle": .choice("UIBarStyle", ["default": 0, "black": 1, "blackTranslucent": 2], skipping: 0), "largeTitles": .on("UIBarPrefersLargeTitles"), "translucent": .ignored, "hidden": .on("UIHidden"), "barPosition": .ignored],
        "toolbar": ["barStyle": .choice("UIBarStyle", ["default": 0, "black": 1, "blackTranslucent": 2], skipping: 0), "translucent": .ignored],
        "tabBar": ["barStyle": .choice("UIBarStyle", ["default": 0, "black": 1], skipping: 0), "translucent": .ignored, "itemPositioning": .propertyChoice("itemPositioning", ["automatic": 0, "fill": 1, "centered": 2]), "selectionIndicatorImage": .ignored],
        "searchBar": ["searchBarStyle": .choice("UISearchBarStyle", ["default": 0, "prominent": 1, "minimal": 2], skipping: 0), "text": .ignored, "placeholder": .ignored, "prompt": .ignored, "translucent": .ignored,
                      "showsCancelButton": .property("showsCancelButton"), "showsBookmarkButton": .property("showsBookmarkButton"), "showsScopeBar": .property("showsScopeBar"), "backgroundImage": .ignored,
                      "barStyle": .choice("UIBarStyle", ["default": 0, "black": 1], skipping: 0)],
        "mapView": ["mapType": .propertyChoice("mapType", ["standard": 0, "satellite": 1, "hybrid": 2, "satelliteFlyover": 3, "hybridFlyover": 4, "mutedStandard": 5]), "showsUserLocation": .property("showsUserLocation"),
                    "zoomEnabled": .property("zoomEnabled"), "scrollEnabled": .property("scrollEnabled"), "rotateEnabled": .property("rotateEnabled"), "pitchEnabled": .property("pitchEnabled"),
                    "showsBuildings": .property("showsBuildings"), "showsCompass": .property("showsCompass"), "showsScale": .property("showsScale"), "showsTraffic": .property("showsTraffic"), "showsPointsOfInterest": .ignored],
        "wkWebView": ["allowsBackForwardNavigationGestures": .on("allowsBackForwardNavigationGestures"), "allowsLinkPreview": .ignored, "customUserAgent": .text("customUserAgent")],
    ]
    /// Colors that aren't common to all views, by element.
    static let colors: [String: [String: Rule]] = [
        "label": ["highlightedColor": .text("UIHighlightedColor"), "shadowColor": .text("UIShadowColor")],
        "switch": ["onTintColor": .property("onTintColor"), "thumbTintColor": .property("thumbTintColor")],
        "slider": ["minimumTrackTintColor": .property("minimumTrackTintColor"), "maximumTrackTintColor": .property("maximumTrackTintColor"), "thumbTintColor": .property("thumbTintColor")],
        "progressView": ["progressTintColor": .property("progressTintColor"), "trackTintColor": .property("trackTintColor")],
        "activityIndicatorView": ["color": .text("UIColor")],
        "pageControl": ["pageIndicatorTintColor": .property("pageIndicatorTintColor"), "currentPageIndicatorTintColor": .property("currentPageIndicatorTintColor")],
        "segmentedControl": ["selectedSegmentTintColor": .property("selectedSegmentTintColor")],
        "tableView": ["separatorColor": .text("UISeparatorColor"), "sectionIndexColor": .text("UISectionIndexColor"), "sectionIndexBackgroundColor": .text("UISectionIndexBackgroundColor"),
                      "sectionIndexTrackingBackgroundColor": .text("UISectionIndexTrackingBackgroundColor")],
        "navigationBar": ["barTintColor": .text("UIBarTintColor")], "toolbar": ["barTintColor": .text("UIBarTintColor")],
        "tabBar": ["barTintColor": .text("UIBarTintColor"), "selectedImageTintColor": .ignored, "unselectedItemTintColor": .property("unselectedItemTintColor")],
        "searchBar": ["barTintColor": .text("UIBarTintColor")],
    ]
    static let insets: [String: [String: String]] = [
        "button": ["contentEdgeInsets": "UIContentEdgeInsets", "titleEdgeInsets": "UITitleEdgeInsets", "imageEdgeInsets": "UIImageEdgeInsets"],
        "tableView": ["separatorInset": "UISeparatorInset"], "tableViewCell": ["separatorInset": "UISeparatorInset"],
    ]
}

extension InterfaceBuilder {
    func apply(_ rule: InterfaceViews.Rule, _ value: String, to object: NibObject, _ name: String, _ element: String, in nib: Nib) {
        func unknown() { note("\(element) \(name)=\(value)") }
        switch rule {
        case .on(let key): if value == "YES" { object[key] = .bool(true) }
        case .off(let key, let stored): if value == "NO" { object[key] = .bool(stored) }
        case .int(let key): if let number = Double(value) { object[key] = .int(Int(number)) } else { unknown() }
        case .float(let key): if let number = Double(value) { object[key] = .float(number) } else { unknown() }
        case .double(let key): if let number = Double(value) { object[key] = .double(number) } else { unknown() }
        case .text(let key): object[key] = .text(value)
        case .choice(let key, let names, let skipped):
            guard let number = names[value] ?? Int(value) else { return unknown() }
            if number != skipped { object[key] = .int(number) }
        case .property(let path):
            if value == "YES" || value == "NO" { set(path, .number(value == "YES" ? 1 : 0), on: object, in: nib) }
            else if let number = Int(value) { set(path, .number(number), on: object, in: nib) }
            else if let number = Double(value) { set(path, .number(number), on: object, in: nib) }
            else { set(path, .text(value), on: object, in: nib) }
        case .propertyChoice(let path, let names):
            if let number = names[value] ?? Int(value) { set(path, .number(number), on: object, in: nib) } else { unknown() }
        case .ignored: break
        }
    }

    /// Makes a view and everything inside it.
    /// - Parameter kind: the UIKit class, when it isn't the element's usual one.
    func view(_ node: MarkupNode, in nib: Nib, controller: MarkupNode?, as kind: String? = nil) -> NibObject? {
        guard let kind = kind ?? InterfaceViews.classes[node.name] else {
            note(node.name)
            return nil
        }
        let object = NibObject(kind, fallback: kind == "UITableViewCellContentView" ? "UIView" : nil)
        register(object, node.id, in: nib)
        setClass(object, node)

        // Where it is
        if let frame = node.child(for: "frame"), frame.name == "rect" {
            let (x, y, width, height) = (frame.number("x") ?? 0, frame.number("y") ?? 0, frame.number("width") ?? 0, frame.number("height") ?? 0)
            object["UIBounds"] = .numbers([0, 0, width, height])
            object["UICenter"] = .numbers([x + width / 2, y + height / 2])
        } else {
            object["UIBounds"] = .numbers([0, 0, 0, 0])
            object["UICenter"] = .numbers([0, 0])
        }
        let isBar = ["UINavigationBar", "UIToolbar", "UITabBar"].contains(kind)
        var mask = 0
        if let sizing = node.child(for: "autoresizingMask") {
            mask = ["flexibleMinX": 1, "widthSizable": 2, "flexibleMaxX": 4, "flexibleMinY": 8, "heightSizable": 16, "flexibleMaxY": 32].reduce(0) { sizing.isOn($1.key) ? $0 | $1.value : $0 }
            if mask == 0, isBar { mask = kind == "UINavigationBar" ? 2 : 10 }
        } else if !isBar { mask = 36 }
        if mask != 0 { object["UIAutoresizingMask"] = .int(mask) }
        if node.isOff("translatesAutoresizingMaskIntoConstraints") { object["UIViewDoesNotTranslateAutoresizingMaskIntoConstraints"] = .bool(true) }
        for (key, prefix, usual) in [("UIViewContentHuggingPriority", "HuggingPriority", 250.0), ("UIViewContentCompressionResistancePriority", "CompressionResistancePriority", 750.0)] {
            let (h, v) = (node.number("horizontal" + prefix) ?? usual, node.number("vertical" + prefix) ?? usual)
            if h != usual || v != usual { object[key] = .text("{\(Self.long(h)), \(Self.long(v))}") }
        }

        // How it looks
        object["UIDeepDrawRect"] = .bool(true)
        if !node.isOff("opaque"), !isBar || kind == "UITabBar", kind != "UIDatePicker", kind != "UISearchBar" { object["UIOpaque"] = .bool(true) }
        object["UIAutoresizeSubviews"] = .bool(!node.isOff("autoresizesSubviews"))
        if let mode = node["contentMode"] {
            if let number = InterfaceNames.contentMode[mode] { if number != 0 { object["UIContentMode"] = .int(number) } } else { note("contentMode \(mode)") }
        }
        if node.isOn("preservesSuperviewLayoutMargins") {
            object["UIViewPreservesSuperviewMargins"] = .bool(true)
            object["UIViewPreservesSpecificSuperviewMargins"] = .int(15)
        }
        object["UIViewSemanticContentAttribute"] = .int(0)
        object["UIViewLargeContentStoredProperties"] = .null
        let isScroll = ["UIScrollView", "UITableView", "UICollectionView", "UITextView"].contains(kind), isControl = InterfaceViews.controls.contains(kind)
        let own = InterfaceViews.rules[node.name] ?? [:]
        for (name, value) in node.attributes.sorted(by: { $0.key < $1.key }) where !InterfaceViews.ignored.contains(name) {
            guard let rule = own[name] ?? InterfaceViews.view[name] ?? (isScroll ? InterfaceViews.scroll[name] : nil) ?? (isControl ? InterfaceViews.control[name] : nil) else {
                note("\(node.name) \(name)")
                continue
            }
            apply(rule, value, to: object, name, node.name, in: nib)
        }

        // What's in it
        children(of: node, object, in: nib, controller: controller)
        details(of: node, object, in: nib, controller: controller)
        common(node, object, in: nib)
        connect(node, controller: controller)
        return object
    }

    private func children(of node: MarkupNode, _ object: NibObject, in nib: Nib, controller: MarkupNode?) {
        let excluded = variations(of: node, object, in: nib)
        for child in node.children {
            let key = child["key"] ?? ""
            switch child.name {
            case "rect", "autoresizingMask", "connections", "userDefinedRuntimeAttributes", "accessibility", "point", "nil", "string", "mutableString", "variation", "size", "animations",
                 "freeformSimulatedSizeMetrics", "simulatedNavigationBarMetrics", "simulatedTabBarMetrics", "simulatedToolbarMetrics", "simulatedStatusBarMetrics", "gestureRecognizers", "fontDescription",
                 "font", "textInputTraits", "state", "segments", "items", "prototypes", "sections", "cells", "blurEffect", "vibrancyEffect", "collectionViewFlowLayout", "collectionViewLayout", "imageReference",
                 "preferredSymbolConfiguration", "buttonConfiguration", "dataDetectorType", "date", "textAttributes", "wkWebViewConfiguration", "modalPageSheetSimulatedSizeMetrics", "modalFormSheetSimulatedSizeMetrics":
                break // Handled in other places, or only used inside Xcode.
            case "attributedString" where key == "userComments" || key == "attributedText" || key.hasPrefix("attributed"): break
            case "subviews":
                for item in child.children {
                    let inCell = object.kind == "UITableViewCellContentView" && cellLabels.contains(item.id)
                    guard let made = view(item, in: nib, controller: controller, as: inCell && item.name == "label" ? "UITableViewLabel" : nil) else { continue }
                    if !excluded.contains(item.id) { object.append(made, to: "UISubviews") }
                }
            case "constraints":
                for item in child.children where !item.isOn("placeholder") {
                    let made = constraint(item, on: object, in: nib)
                    if !excluded.contains(item.id) { object.append(made, to: "UIViewAutolayoutConstraints") }
                }
            case "viewLayoutGuide": layoutGuide(child, of: object, in: nib)
            case "color":
                guard let value = color(child) else { break }
                if key == "backgroundColor" { object["UIBackgroundColor"] = value } else if key == "tintColor" { object["UITintColor"] = value } else {
                    switch InterfaceViews.colors[node.name]?[key] {
                    case .text(let name): object[name] = value
                    case .property(let path): set(path, value, on: object, in: nib)
                    case .ignored: break
                    default: if key != "textColor" { note("\(node.name) \(key)") }
                    }
                }
            case "inset":
                // The name for each edge is its side: minX is the left.
                let numbers = ["minY", "minX", "maxY", "maxX"].map { child.number($0) ?? 0 }
                if let name = InterfaceViews.insets[node.name]?[key] { object[name] = .numbers(numbers) }
                else if key == "contentInset" { object["UIContentInset"] = .numbers(numbers) }
                else if key == "scrollIndicatorInsets" { object["UIScrollIndicatorInsets"] = .numbers(numbers) }
                else { note("\(node.name) \(key)") }
            case "edgeInsets" where key == "layoutMargins":
                object["UIViewLayoutMargins"] = .numbers(["top", "left", "bottom", "right"].map { child.number($0) ?? 0 })
            case "directionalEdgeInsets" where key == "directionalLayoutMargins":
                object["UIViewLayoutMargins"] = .numbers(["top", "leading", "bottom", "trailing"].map { child.number($0) ?? 0 })
                object["UIViewLayoutMarginsAreDirectional"] = .bool(true)
            default:
                guard InterfaceViews.classes[child.name] != nil || child.name == "tableViewCellContentView" else {
                    note("\(node.name) \(key.isEmpty ? child.name : key)")
                    break
                }
                nested(child, key: key, in: object, nib: nib, controller: controller)
            }
        }
    }

    /// A view that has its own place, such as a table's header.
    private func nested(_ child: MarkupNode, key: String, in object: NibObject, nib: Nib, controller: MarkupNode?) {
        switch (object.kind, key) {
        case ("UITableViewCell", "contentView"):
            guard let content = view(child, in: nib, controller: controller, as: "UITableViewCellContentView") else { return }
            object.append(content, to: "UISubviews")
            object["UIContentView"] = .object(content)
        case ("UICollectionViewCell", "contentView"):
            guard let content = view(child, in: nib, controller: controller) else { return }
            object.append(content, to: "UISubviews")
            object["UIContentView"] = .object(content)
        case ("UIVisualEffectView", "contentView"): object["UIVisualEffectViewContentView"] = view(child, in: nib, controller: controller, as: "_UIVisualEffectContentView").map { .object($0) }
        case ("UITableView", "tableHeaderView"), ("UITableView", "tableFooterView"):
            guard let made = view(child, in: nib, controller: controller) else { return }
            object.append(made, to: "UISubviews")
            object[key == "tableHeaderView" ? "UITableHeaderView" : "UITableFooterView"] = .object(made)
        case ("UICollectionView", "sectionHeaderView"), ("UICollectionView", "sectionFooterView"):
            let kind = key == "sectionHeaderView" ? "UICollectionElementKindSectionHeader" : "UICollectionElementKindSectionFooter"
            prototype(child, in: object, nib: nib, controller: controller, name: "\(kind)/\(child["reuseIdentifier"] ?? "")", nibs: "UICollectionViewSupplementaryViewNibDict", external: "UICollectionViewSupplementaryViewPrototypeNibExternalObjects")
        case (_, "selectedBackgroundView"), (_, "backgroundView"), (_, "accessoryView"), (_, "inputView"), (_, "inputAccessoryView"), (_, "leftView"), (_, "rightView"), (_, "editingAccessoryView"):
            if let made = view(child, in: nib, controller: controller) { set(key, .object(made), on: object, in: nib) }
        case (_, "refreshControl"): if let made = view(child, in: nib, controller: controller) { set(key, .object(made), on: object, in: nib) }
        default: note("\(object.kind) \(key)")
        }
    }

    // MARK: Each kind of view

    private func details(of node: MarkupNode, _ object: NibObject, in nib: Nib, controller: MarkupNode?) {
        if let font = font(node.child(for: "fontDescription"), defaultSize: 17) { object["UIFont"] = font }
        if let traits = node.child(for: "textInputTraits") {
            for (name, value) in traits.attributes.sorted(by: { $0.key < $1.key }) where name != "key" {
                if let rule = InterfaceViews.textInput[name] { apply(rule, value, to: object, name, node.name, in: nib) } else { note("\(node.name) \(name)") }
            }
        }
        // Without this, iOS would start each sentence with a capital.
        if ["UITextField", "UITextView"].contains(object.kind), object["UIAutocapitalizationType"] == nil { object["UIAutocapitalizationType"] = .int(0) }
        func names(_ parent: String) -> NibValue? { node.first(parent).map { child in .int(InterfaceNames.detectors.reduce(0) { child.isOn($1.key) ? $0 | $1.value : $0 }) } }
        func textColor() -> (NibValue, Bool) { color(node.child(for: "textColor")).map { ($0, true) } ?? (systemColor("labelColor"), false) }
        let alignment = node["textAlignment"].flatMap { InterfaceNames.textAlignment[$0] } ?? 4

        if ["UIScrollView", "UITableView", "UICollectionView", "UITextView"].contains(object.kind) {
            object["UIScrollViewIndicatorInsetAdjustmentBehavior"] = .int(1)
            object["UIBouncesZoom"] = .bool(!node.isOff("bouncesZoom"))
            object["UIScrollViewContentInsetAdjustmentBehavior"] = .int(["scrollableAxes": 1, "never": 2, "always": 3][node["contentInsetAdjustmentBehavior"] ?? ""] ?? 0)
        }
        switch object.kind {
        case "UILabel", "UITableViewLabel":
            object["UIText"] = text(of: node, "text") ?? .text("")
            if let text = attributedText(node.child(for: "attributedText")) { object["UIAttributedText"] = text }
            let (color, isSet) = textColor()
            object["UITextColor"] = color
            object["UIDisableUpdateTextColorOnTraitCollectionChange"] = .bool(isSet)
            object["UIShadowOffset"] = .numbers(node.child(for: "shadowOffset").map { [$0.number("width") ?? 0, $0.number("height") ?? 0] } ?? [0, -1])
            object["UITextAlignment"] = .int(alignment)
            let size = node.child(for: "fontDescription")?.number("pointSize") ?? 17
            if !node.isOff("adjustsFontSizeToFit"), node["minimumScaleFactor"] != nil || (node.number("minimumFontSize") ?? 0) > 0 {
                object["UIAdjustsFontSizeToFit"] = .bool(true)
                let scale = node.number("minimumScaleFactor") ?? 0
                object["UIMinimumFontSize"] = .float(scale > 0 ? scale * size : node.number("minimumFontSize") ?? 0)
                object["UIMinimumScaleFactor"] = .float(scale > 0 ? scale : (node.number("minimumFontSize") ?? 0) / size)
            }
        case "UIButton": button(node, object, in: nib)
        case "UIImageView":
            object["UIImage"] = image(node)
            object["UIHighlightedImage"] = image(node, "highlightedImage")
            object["UIPreferredSymbolConfiguration"] = symbolConfiguration(node.child(for: "preferredSymbolConfiguration"))
        case "UITextField":
            object["UIText"] = text(of: node, "text")
            object["UIPlaceholder"] = text(of: node, "placeholder")
            let (color, isSet) = textColor()
            (object["UITextColor"], object["UIDisableTextColorUpdateOnTraitCollectionChange"]) = (color, .bool(isSet))
            object["UITextAlignment"] = .int(alignment)
            object["UIAdjustsFontSizeToFit"] = .bool(!node.isOff("adjustsFontSizeToFit"))
            object["UIClearButtonOffset"] = .numbers([3, 1])
            if let text = attributedText(node.child(for: "attributedText")) { object["UIAttributedText"] = text }
        case "UITextView":
            object["UIText"] = text(of: node, "text")
            if let text = attributedText(node.child(for: "attributedText")) { object["UIAttributedText"] = text }
            if let color = color(node.child(for: "textColor")) { object["UITextColor"] = color } else { object["UITextColor"] = systemColor("labelColor") }
            object["UITextAlignment"] = .int(alignment)
            object["UITextAllowsNumberPadPopover"] = .bool(true)
            object["UIDataDetectorTypes"] = names("dataDetectorType")
            if let bounds = object["UIBounds"], case .bytes(let bytes) = bounds { object["UIContentSize"] = .bytes([7] + bytes[17...]) }
        case "UISwitch": object["UISwitchEnabled"] = .bool(!node.isOff("enabled"))
        case "UISlider":
            for (name, path) in [("minimumValueImage", "minimumValueImage"), ("maximumValueImage", "maximumValueImage")] { if let image = image(node, name) { set(path, image, on: object, in: nib) } }
        case "UISegmentedControl":
            let segments = node.first("segments")?.children ?? []
            let made = segments.enumerated().map { index, segment -> NibObject in
                let part = NibObject("UISegment", [("UIBounds", .numbers([0, 0, 0, 32])), ("UICenter", .numbers([0, 16])), ("UIDeepDrawRect", .bool(true)), ("UIAutoresizeSubviews", .bool(true))])
                part["UISegmentInfo"] = image(segment) ?? text(segment["title"] ?? "", for: node, "segmentTitles[\(index)]")
                part["UISegmentStyle"] = .int(5)
                if index > 0 { part["UISegmentPosition"] = .int(index == segments.count - 1 ? 1 : 3) }
                if segment.isOff("enabled") { afterwards { [self] in note("disabled segments") } }
                nib.objects.append(part)
                return part
            }
            object["UISubviews"] = .list(made, type: "NSMutableArray")
            object["UISegments"] = .list(made, type: "NSMutableArray")
            object["UIPointerInteractionEnabled"] = .bool(true)
            if let vertical = object["UIContentVerticalAlignment"] { object["UIContentVerticalAlignment2"] = vertical }
        case "UIActivityIndicatorView":
            let style = ["whiteLarge": (0, 101), "white": (1, 100), "gray": (2, 100), "medium": (1, 100), "large": (0, 101)][node["style"] ?? "medium"] ?? (1, 100)
            object["UIActivityIndicatorViewStyle"] = .int(style.0)
            object["UIActivityIndicatorViewStyle-Modern"] = .int(style.1)
            object["UIHidesWhenStopped"] = .bool(node.isOn("hidesWhenStopped"))
            object["UIDisableUpdateColorOnTraitCollectionChange"] = object["UIColor"] == nil ? nil : .bool(true)
            if object["UIColor"] == nil {
                if node["style"]?.hasPrefix("white") == true { object["UIColor"] = systemColor("whiteColor", white: 1) } else { object["UIColor"] = .null }
            }
        case "UIDatePicker":
            for date in node.all("date") {
                guard let key = date["key"], let time = date.number("timeIntervalSinceReferenceDate") else { continue }
                if key == "date", node.isOn("useCurrentDate") { continue }
                set(key, .object(NibObject("NSDate", [("NS.time", .double(time))])), on: object, in: nib)
            }
        case "UIStackView": stack(node, object)
        case "UIVisualEffectView":
            object["UIVisualEffectViewEffect"] = effect(node).map { .object($0) }
            object["UIVisualEffectViewGroupName"] = .null
            object["UIShouldNotAdaptToMaterials"] = .bool(true)
        case "UITableView": table(node, object, in: nib, controller: controller)
        case "UITableViewCell": tableCell(node, object, in: nib)
        case "UICollectionViewCell": (object["UISystemBackgroundView"], object["UIContentConfigurationView"]) = (.null, .null)
        case "_UIVisualEffectContentView": object["UIShouldNotAdaptToMaterials"] = .bool(true)
        case "UICollectionView": collection(node, object, in: nib, controller: controller)
        case "UINavigationBar", "UIToolbar", "UITabBar":
            object["UIViewContentHuggingPriority"] = .text("{250, 250}")
            object["UIBarTranslucence"] = .int(node.isOff("translucent") ? 2 : 1)
            if object.kind == "UINavigationBar" { object["UIBarPosition"] = .int(2) } else if object.kind == "UIToolbar" { object["UIBarPosition"] = .int(1) }
            for (key, name) in [("titleTextAttributes", "UITitleTextAttributes"), ("largeTitleTextAttributes", "UIBarLargeTitleTextAttributes")] {
                guard let attributes = node.child(for: key) else { continue }
                var pairs: [(NibValue, NibValue)] = []
                if let color = color(attributes.child(for: "textColor")) { pairs.append((.text("NSColor"), color)) }
                if let font = font(attributes.child(for: "fontDescription")) { pairs.append((.text("NSFont"), font)) }
                object[name] = .dictionary(pairs)
            }
            let items = node.first("items")?.children ?? []
            if !items.isEmpty {
                object["UIItems"] = .list(items.compactMap { item in
                    switch item.name {
                    case "barButtonItem": return barButton(item, in: nib, controller: controller)
                    case "navigationItem": return navigationItem(item, in: nib, controller: controller)
                    case "tabBarItem": return tabBarItem(item, in: nib)
                    default: note(item.name); return nil
                    }
                })
            }
        case "UISearchBar":
            object["UIText"] = .text(node["text"] ?? "")
            object["UIPlaceholder"] = text(of: node, "placeholder")
            object["UISearchBarTranslucence"] = .int(node.isOff("translucent") ? 2 : 1)
            object["UIViewContentHuggingPriority"] = object["UIViewContentHuggingPriority"] ?? .text("{250, 250}")
            for key in ["UIEnablesReturnKeyAutomatically", "UISecureTextEntry"] where object[key] == nil { object[key] = .bool(false) }
        case "WKWebView":
            let settings = node.child(for: "configuration")
            object["configuration"] = .object(NibObject("WKWebViewConfiguration", [
                ("preferences", .object(NibObject("WKPreferences", [("javaScriptEnabled", .bool(true)), ("minimumFontSize", .double(settings?.child(for: "preferences")?.number("minimumFontSize") ?? 0)),
                                                                    ("javaScriptCanOpenWindowsAutomatically", .bool(settings?.child(for: "preferences")?.isOn("javaScriptCanOpenWindowsAutomatically") ?? false))]))),
                ("allowsAirPlayForMediaPlayback", .bool(!(settings?.isOff("allowsAirPlayForMediaPlayback") ?? false))), ("allowsInlineMediaPlayback", .bool(settings?.isOn("allowsInlineMediaPlayback") ?? false)),
                ("allowsPictureInPictureMediaPlayback", .bool(true)), ("mediaTypesRequiringUserActionForPlayback", .bool(settings?.child(for: "mediaTypesRequiringUserActionForPlayback")?.isOn("all") ?? false)),
                ("textInteractionGesturesEnabled", .bool(true)), ("longPressActionsEnabled", .bool(true)), ("systemPreviewEnabled", .bool(true)), ("dragLiftDelay", .int(0)),
            ]))
            object["allowsLinkPreview"] = .bool(!node.isOff("allowsLinkPreview"))
        default: break
        }
        let gestures = node.first("gestureRecognizers")
        if let gestures, !gestures.children.isEmpty {
            // Older files list them inside the view, and connect them as well.
            for item in gestures.children where !item.id.isEmpty && item.name != "gestureRecognizer" { _ = gesture(item, in: nib) }
        }
    }

    private func stack(_ node: MarkupNode, _ object: NibObject) {
        object["UIStackViewArrangedSubviews"] = .list({ if case .object(let list)? = object["UISubviews"] { return list.items } else { return [] } }())
        let isVertical = node["axis"] == "vertical"
        object["UIStackViewAxis"] = .int(isVertical ? 1 : 0)
        object["UIStackViewDistribution"] = .int(["fillEqually": 1, "fillProportionally": 2, "equalSpacing": 3, "equalCentering": 4][node["distribution"] ?? ""] ?? 0)
        object["UIStackViewAlignment"] = .int(["top": 1, "leading": 1, "firstBaseline": 2, "center": 3, "bottom": 4, "trailing": 4, "lastBaseline": 5][node["alignment"] ?? ""] ?? 0)
        object["UIStackViewSpacing"] = .double(node.number("spacing") ?? (node["spacingType"] == "standard" ? 8 : 0))
        object["UIStackViewBaselineRelative"] = .bool(node.isOn("baselineRelativeArrangement"))
        object["UIStackViewLayoutMarginsRelative"] = .bool(node["layoutMarginsRelativeArrangement"].map { $0 == "YES" } ?? (object["UIViewLayoutMargins"] != nil))
        if object["UIViewLayoutMargins"] == nil { object["UIViewLayoutMargins"] = .numbers([0, 0, 0, 0]) }
    }

    private func effect(_ node: MarkupNode) -> NibObject? {
        func blur(_ node: MarkupNode?, _ prefix: String, on object: NibObject) {
            guard let style = node?["style"], let number = InterfaceNames.blur[style] else { return }
            if number >= 6 { object[prefix + "MaterialStyle"] = .int(number) }
            let isBright = number == 5 || number == 10
            object[prefix + "AutomaticStyle"] = .int(isBright ? 5 : number >= 6 ? 4 : number == 3 ? 2 : number)
            object[prefix + "Style"] = .int(isBright ? 0 : number >= 3 ? 1 : number)
        }
        if let node = node.first("blurEffect") {
            let object = NibObject("UIBlurEffect")
            blur(node, "UIBlurEffect", on: object)
            return object
        }
        guard let node = node.first("vibrancyEffect") else { return nil }
        let object = NibObject("UIVibrancyEffect")
        object["UIVibrancyEffectVibrancyStyle"] = node["style"].flatMap { InterfaceNames.vibrancy[$0] }.map { .int($0) }
        blur(node.first("blurEffect"), "UIVibrancyEffectBlur", on: object)
        return object
    }

    private func button(_ node: MarkupNode, _ object: NibObject, in nib: Nib) {
        object["UIButtonType"] = .int(InterfaceNames.button[node["buttonType"] ?? "custom"] ?? 0)
        object["UIAdjustsImageWhenHighlighted"] = .bool(!node.isOff("adjustsImageWhenHighlighted"))
        object["UIAdjustsImageWhenDisabled"] = .bool(!node.isOff("adjustsImageWhenDisabled"))
        let states = node.all("state").compactMap { state -> (NibValue, NibValue)? in
            guard let name = state["key"], let number = InterfaceNames.states[name] else { return nil }
            let content = NibObject("UIButtonContent")
            if let title = state["title"] ?? state.child(for: "title").map(Self.contents) { content["UITitle"] = text(title, for: node, name + "Title") }
            content["UIAttributedTitle"] = attributedText(state.child(for: "attributedTitle"))
            content["UITitleColor"] = color(state.child(for: "titleColor"))
            content["UIShadowColor"] = color(state.child(for: "titleShadowColor"))
            content["UIImage"] = image(state)
            content["UIBackgroundImage"] = image(state, "backgroundImage")
            content["UIPreferredSymbolConfiguration"] = symbolConfiguration(state.child(for: "preferredSymbolConfiguration"))
            return content.values.isEmpty ? nil : (.number(number), .object(content))
        }
        object["UIButtonConfiguration"] = .null
        if let settings = node.child(for: "configuration") {
            let made = configuration(settings, of: node)
            object["UIButtonConfiguration"] = .object(made)
        } else {
            if !states.isEmpty { object["UIButtonStatefulContent"] = .dictionary(states, type: "NSMutableDictionary") }
            if let mode = node["lineBreakMode"].flatMap({ InterfaceNames.lineBreak[$0] }), mode != 5 { set("titleLabel.lineBreakMode", .number(mode), on: object, in: nib) }
        }
    }

    private func configuration(_ node: MarkupNode, of button: MarkupNode) -> NibObject {
        let clear = systemColor("clearColor", alpha: 0)
        let background = NibObject("UIBackgroundConfiguration"), settings = node.child(for: "background")
        let fill = settings.flatMap { color($0.child(for: "backgroundColor")) }, stroke = settings.flatMap { color($0.child(for: "strokeColor")) }, picture = settings.flatMap { image($0) }
        let radius = settings?.number("cornerRadius"), mode = settings?["imageContentMode"].flatMap { InterfaceNames.contentMode[$0] }
        for (key, value, isSet) in [
            ("customView", .null, false), ("cornerRadius", .double(radius ?? 5.95), radius != nil), ("maskedCorners", .int(15), false), ("backgroundColor", fill ?? clear, fill != nil),
            ("backgroundColorTransformerIdentifier", .int(0), false), ("visualEffect", .null, false), ("visualEffectGroupName", .null, false), ("image", picture ?? .null, picture != nil),
            ("imageContentMode", .int(mode ?? 0), mode != nil), ("backgroundInsets", .text("{0, 0, 0, 0}"), false), ("edgesAddingLayoutMarginsToBackgroundInsets", .int(0), false),
            ("strokeColor", stroke ?? clear, stroke != nil), ("strokeColorTransformerIdentifier", .int(0), false), ("strokeWidth", .double(settings?.number("strokeWidth") ?? 0), settings?["strokeWidth"] != nil), ("strokeOutset", .double(settings?.number("strokeOutset") ?? 0), false),
        ] as [(String, NibValue, Bool)] {
            background[key] = value
            background["hasCustomized-" + key] = .bool(isSet)
        }
        for key in ["visualEffectblurClippingMode", "strokeLocation", "defaultStyle", "defaultStyle_v2"] { background[key] = .int(0) }

        func title(_ name: String, _ usual: String) -> NibValue {
            if let text = attributedText(node.child(for: "attributed" + name.prefix(1).uppercased() + name.dropFirst())) { return text }
            guard let value = node[name] ?? node.child(for: name).map(Self.contents), !value.isEmpty else { return .null }
            var pairs: [(NibValue, NibValue)] = []
            if let font = font(node.child(for: name + "FontDescription")) { pairs.append((.text("NSFont"), font)) }
            return .object(NibObject("NSAttributedString", [("NSString", text(value, for: button, "configuration." + name)), ("NSAttributes", pairs.isEmpty ? nil : .dictionary(pairs))]))
        }
        func number(_ attribute: String, _ names: [String: Int]) -> NibValue { .int(node[attribute].flatMap { names[$0] } ?? 0) }
        let object = NibObject("UIButtonConfiguration")
        for (key, value) in [
            ("ButtonStyle", number("style", ["plain": 0, "gray": 1, "tinted": 2, "filled": 3, "borderless": 0, "bordered": 1, "borderedTinted": 2, "borderedProminent": 3])), ("Background", .object(background)),
            ("CornerStyle", number("cornerStyle", ["fixed": -1, "dynamic": 0, "small": 1, "medium": 2, "large": 3, "capsule": 4])), ("ButtonSize", number("buttonSize", ["medium": 0, "small": 1, "mini": 2, "large": 3])),
            ("MacIdiomStyle", .int(0)), ("BaseBackgroundColor", color(node.child(for: "baseBackgroundColor")) ?? .null), ("BaseForegroundColor", color(node.child(for: "baseForegroundColor")) ?? .null),
            ("Image", image(node) ?? .null), ("PreferredSymbolConfigurationForImage", symbolConfiguration(node.child(for: "preferredSymbolConfigurationForImage")) ?? .null), ("SymbolContentTransition", .null),
            ("ShowsActivityIndicator", .bool(node.isOn("showsActivityIndicator"))), ("Title", title("title", "")), ("Subtitle", title("subtitle", "")),
            ("ImagePlacement", number("imagePlacement", ["top": 1, "leading": 2, "bottom": 4, "trailing": 8])), ("ImagePadding", .float(node.number("imagePadding") ?? 0)),
            ("TitlePadding", .float(node.number("titlePadding") ?? 1)), ("TitleAlignment", number("titleAlignment", ["automatic": 0, "leading": 1, "center": 2, "trailing": 3])),
        ] as [(String, NibValue)] { object["UIButtonConfiguration" + key] = value }
        if node["imagePlacement"] == nil { object["UIButtonConfigurationImagePlacement"] = .int(2) }
        if node.child(for: "contentInsets") != nil { note("button padding") }
        return object
    }

    // MARK: Tables and grids

    /// The labels inside cells that UIKit treats as the cell's own.
    private var cellLabels: Set<String> {
        if let known = knownCellLabels { return known }
        var found: Set<String> = []
        func walk(_ node: MarkupNode) {
            if node.name == "tableViewCell" { found.formUnion([node["textLabel"], node["detailTextLabel"]].compactMap { $0 }) }
            node.children.forEach(walk)
        }
        walk(document)
        knownCellLabels = found
        return found
    }

    private func table(_ node: MarkupNode, _ object: NibObject, in nib: Nib, controller: MarkupNode?) {
        let style = ["grouped": 1, "insetGrouped": 2][node["style"] ?? ""] ?? 0
        object["UITableViewStyle"] = .int(style)
        object["UIStyle"] = .int(style == 0 ? 0 : 1)
        if node["separatorStyle"] == "none" { object["UISeparatorStyleIOS9AndLater"] = .int(0) } else {
            object["UISeparatorStyle"] = .int(1)
            object["UISeparatorStyleIOS5AndLater"] = .int(1)
        }
        for (name, key, usual) in [("rowHeight", "UIRowHeight", -1.0), ("sectionHeaderHeight", "UISectionHeaderHeight", 28), ("sectionFooterHeight", "UISectionFooterHeight", 28), ("estimatedRowHeight", "UIEstimatedRowHeight", 0),
                                   ("estimatedSectionHeaderHeight", "UIEstimatedSectionHeaderHeight", 0), ("estimatedSectionFooterHeight", "UIEstimatedSectionFooterHeight", 0)] {
            object[key] = .float(node.number(name) ?? usual)
        }
        object["UIFillerRowHeight"] = .double(0)
        object["UISectionHeaderTopPadding"] = .double(-1)
        object["UIPrefetchingEnabled"] = .bool(true)
        object["UIInsetsContentViewsToSafeArea"] = .bool(!node.isOff("contentViewInsetsToSafeArea"))
        object["UISeparatorInsetReference"] = .int(node["separatorInsetReference"] == "fromSafeArea" ? 1 : 0)
        for cell in node.first("prototypes")?.children ?? [] {
            guard let name = cell["reuseIdentifier"], !name.isEmpty else { continue } // Xcode leaves these out too.
            prototype(cell, in: object, nib: nib, controller: controller, name: name, nibs: "UITableViewCellPrototypeNibs", external: "UITableViewCellPrototypeNibExternalObjects")
        }
        guard let sections = node.first("sections"), !sections.children.isEmpty || node["dataMode"] == "static" else { return }
        let source = NibObject("UITableViewDataSource"), made = sections.children.map { section -> NibObject in
            let object = NibObject("UITableViewSection")
            object["UITableSectionHeaderTitle"] = text(of: section, "headerTitle")
            object["UITableSectionFooterTitle"] = text(of: section, "footerTitle")
            object["UITableSectionRows"] = .list((section.first("cells")?.children ?? []).compactMap { cell in
                guard let made = view(cell, in: nib, controller: controller) else { return nil }
                return NibObject("UITableViewRow", [("UITableRowCell", .object(made)), ("UITableRowHeight", .float(cell.number("rowHeight") ?? -1))])
            })
            register(object, section.id, in: nib)
            return object
        }
        source["UITableSections"] = .list(made)
        nib.topLevel.append(source)
        nib.connect("staticDataSource", nib.owner, source)
    }

    /// A cell that the app copies as needed. Each is a complete file inside this one.
    private func prototype(_ node: MarkupNode, in object: NibObject, nib: Nib, controller: MarkupNode?, name: String, nibs: String, external: String) {
        func add(_ value: NibObject, to key: String) {
            if case .object(let known)? = object[key] {
                object[key] = .object(.collection("NSMutableDictionary", known.values.dropFirst().map(\.value) + [.text(name), .object(value)]))
            } else { object[key] = .dictionary([(.text(name), .object(value))], type: "NSMutableDictionary") }
        }
        let inner = newNib(in: nib) { inner in
            add(NibObject("UINib", [("captureEnclosingNIBBundleOnDecode", .bool(true)), ("archiveData", .object(NibObject("NSData", [("NS.bytes", .bytes([UInt8](inner.encoded(proxies: [inner.owner, inner.responder]))))])))]), to: nibs)
            if case .object(let objects) = Self.external(inner, type: "NSMutableDictionary") { add(objects, to: external) }
        }
        if let cell = view(node, in: inner, controller: controller) { inner.topLevel.insert(cell, at: 0) }
    }

    private func tableCell(_ node: MarkupNode, _ object: NibObject, in nib: Nib) {
        if object["UIBackgroundColor"] != nil { object["UITableCellBackgroundColorSet"] = .bool(true) }
        object["UISystemBackgroundView"] = .null
        object["UIContentConfigurationView"] = .null
        if let style = ["IBUITableViewCellStyleValue1": 1, "IBUITableViewCellStyleValue2": 2, "IBUITableViewCellStyleSubtitle": 3][node["style"] ?? ""] { object["UITableViewCellStyle"] = .int(style) }
        for (name, key) in [("textLabel", "UITextLabel"), ("detailTextLabel", "UIDetailTextLabel"), ("imageView", "UIImageView")] {
            object[key] = node[name].flatMap { made[$0] }.map { .object($0) } ?? .null
        }
    }

    private func collection(_ node: MarkupNode, _ object: NibObject, in nib: Nib, controller: MarkupNode?) {
        object["UIDelegate"] = .null
        object["UIAllowsUserInitiatedMultipleSelection"] = .bool(true)
        object["UICollectionViewPrefetchingEnabled"] = .bool(!node.isOff("prefetchingEnabled"))
        if let layout = node.child(for: "collectionViewLayout") {
            object["UICollectionLayout"] = .object(flowLayout(layout, in: nib))
        }
        for cell in node.first("cells")?.children ?? [] {
            guard let name = cell["reuseIdentifier"], !name.isEmpty else { continue }
            prototype(cell, in: object, nib: nib, controller: controller, name: name, nibs: "UICollectionViewCellNibDict", external: "UICollectionViewCellPrototypeNibExternalObjects")
        }
    }

    func flowLayout(_ node: MarkupNode, in nib: Nib) -> NibObject {
        let object = NibObject(node.name == "collectionViewFlowLayout" ? "UICollectionViewFlowLayout" : "UICollectionViewLayout")
        setClass(object, node)
        register(object, node.id, in: nib)
        common(node, object, in: nib)
        guard node.name == "collectionViewFlowLayout" else { return object }
        for (name, key) in [("minimumLineSpacing", "UILineSpacing"), ("minimumInteritemSpacing", "UIInteritemSpacing")] { if let number = node.number(name), number != 10 { object[key] = .float(number) } }
        for (name, key) in [("itemSize", "UIItemSize"), ("headerReferenceSize", "UIHeaderReferenceSize"), ("footerReferenceSize", "UIFooterReferenceSize")] {
            guard let size = node.child(for: name) else { continue }
            let numbers = [size.number("width") ?? 0, size.number("height") ?? 0]
            if numbers != [0, 0] { object[key] = .numbers(numbers) }
        }
        if let inset = node.child(for: "sectionInset") {
            let numbers = ["minY", "minX", "maxY", "maxX"].map { inset.number($0) ?? 0 }
            if numbers != [0, 0, 0, 0] { object["UISectionInset"] = .numbers(numbers) }
        }
        if node["scrollDirection"] == "horizontal" { object["UIScrollDirection"] = .int(1) }
        if node.isOn("sectionHeadersPinToVisibleBounds") { set("sectionHeadersPinToVisibleBounds", .number(1), on: object, in: nib) }
        if node.isOn("sectionFootersPinToVisibleBounds") { set("sectionFootersPinToVisibleBounds", .number(1), on: object, in: nib) }
        if let reference = ["contentInset": 0, "safeArea": 1, "layoutMargins": 2][node["sectionInsetReference"] ?? ""] { set("sectionInsetReference", .number(reference), on: object, in: nib) }
        // UICollectionViewFlowLayout.automaticSize is the largest number there is.
        let estimate = node.isOn("automaticEstimatedItemSize") ? "{1.7976931348623157e+308, 1.7976931348623157e+308}"
            : node.child(for: "estimatedItemSize").map { "{\(Self.long($0.number("width") ?? 0)), \(Self.long($0.number("height") ?? 0))}" }
        if let estimate { set("estimatedItemSize", .object(NibObject("NSValue", [("NS.special", .int(2)), ("NS.sizeval", .text(estimate))])), on: object, in: nib) }
        return object
    }

    // MARK: Bars

    func barButton(_ node: MarkupNode, in nib: Nib, controller: MarkupNode?) -> NibObject {
        let object = NibObject("UIBarButtonItem", [("UIEnabled", .bool(!node.isOff("enabled"))), ("UIStyle", .int(node["style"] == "done" || node["style"] == "prominent" ? 2 : 1))])
        setClass(object, node)
        register(object, node.id, in: nib)
        object["UITitle"] = text(of: node, "title")
        object["UIImage"] = image(node)
        object["UILandscapeImagePhone"] = image(node, "landscapeImage")
        object["UITag"] = node.number("tag").flatMap { $0 == 0 ? nil : .int(Int($0)) }
        object["UIWidth"] = node.number("width").map { .float($0) }
        if let item = node["systemItem"].flatMap({ InterfaceNames.barItem[$0] }) {
            object["UIIsSystemItem"] = .bool(true)
            object["UISystemItem"] = .int(item)
        }
        if let color = color(node.child(for: "tintColor")) { object["UITintColor"] = color }
        if let custom = node.children.first(where: { $0["key"] == "customView" }) { object["UICustomView"] = view(custom, in: nib, controller: controller).map { .object($0) } }
        common(node, object, in: nib)
        connect(node, controller: controller)
        return object
    }

    func navigationItem(_ node: MarkupNode, in nib: Nib, controller: MarkupNode?) -> NibObject {
        let object = NibObject("UINavigationItem")
        setClass(object, node)
        register(object, node.id, in: nib)
        object["UITitle"] = text(of: node, "title")
        object["UIPrompt"] = text(of: node, "prompt")
        for (side, key) in [("left", "UILeftBarButtonItem"), ("right", "UIRightBarButtonItem")] {
            let items = (node.child(for: side + "BarButtonItem").map { [$0] } ?? []) + (node.first(side + "BarButtonItems")?.children ?? [])
            guard !items.isEmpty else { continue }
            let made = items.map { barButton($0, in: nib, controller: controller) }
            object[key] = .object(made[0])
            object[key + "s"] = .list(made)
        }
        if let back = node.child(for: "backBarButtonItem") { object["UIBackBarButtonItem"] = .object(barButton(back, in: nib, controller: controller)) }
        if let title = node.child(for: "titleView") { object["UITitleView"] = view(title, in: nib, controller: controller).map { .object($0) } }
        if node.isOn("leftItemsSupplementBackButton") { object["UILeftItemsSupplementBackButton"] = .bool(true) }
        for (name, key) in [("prompt", "UIPrompt"), ("backBarButtonItem", "UIBackBarButtonItem"), ("titleView", "UITitleView")] {
            if let value = object[key] { set(name, value, on: object, in: nib) }
        }
        if node.isOn("hidesBackButton") { set("hidesBackButton", .number(1), on: object, in: nib) }
        object["UICenterItemGroups"] = .list([])
        object["UILargeTitleDisplayMode"] = .int(["always": 1, "never": 2][node["largeTitleDisplayMode"] ?? ""] ?? 0)
        common(node, object, in: nib)
        connect(node, controller: controller)
        return object
    }

    func tabBarItem(_ node: MarkupNode, in nib: Nib) -> NibObject {
        let object = NibObject("UITabBarItem", [("UIEnabled", .bool(!node.isOff("enabled")))])
        setClass(object, node)
        register(object, node.id, in: nib)
        object["UITitle"] = text(of: node, "title")
        object["UIImage"] = image(node)
        object["UISelectedImage"] = image(node, "selectedImage")
        if let image = object["UISelectedImage"] { set("selectedImage", image, on: object, in: nib) }
        object["UIBadgeValue"] = node["badgeValue"].map { .text($0) }
        object["UIBadgeColor"] = color(node.child(for: "badgeColor"))
        object["UITag"] = node.number("tag").flatMap { $0 == 0 ? nil : .int(Int($0)) }
        if let item = node["systemItem"].flatMap({ InterfaceNames.tabItem[$0] }) {
            object["UIIsSystemItem"] = .bool(true)
            object["UISystemItem"] = .int(item)
        }
        common(node, object, in: nib)
        return object
    }

    // MARK: Touches

    func gesture(_ node: MarkupNode, in nib: Nib) -> NibObject? {
        let kinds = ["tapGestureRecognizer": "UITapGestureRecognizer", "pongPressGestureRecognizer": "UILongPressGestureRecognizer", "longPressGestureRecognizer": "UILongPressGestureRecognizer",
                     "panGestureRecognizer": "UIPanGestureRecognizer", "pinchGestureRecognizer": "UIPinchGestureRecognizer", "rotationGestureRecognizer": "UIRotationGestureRecognizer",
                     "swipeGestureRecognizer": "UISwipeGestureRecognizer", "screenEdgePanGestureRecognizer": "UIScreenEdgePanGestureRecognizer", "customGestureRecognizer": "UIGestureRecognizer"]
        guard let kind = kinds[node.name] else { return nil }
        let object = NibObject(kind, [("UIGestureRecognizer.allowedTouchTypes", .int(15)), ("UIGestureRecognizer.requiresExclusiveTouchType", .bool(true))])
        setClass(object, node)
        register(object, node.id, in: nib)
        func number(_ name: String, _ usual: Int) { set(name, .number(node.number(name).map { Int($0) } ?? usual), on: object, in: nib) }
        switch kind {
        case "UITapGestureRecognizer":
            object["UITapGestureRecognizer._imp"] = .object(NibObject("UITapRecognizer", [("UITapRecognizer.numberOfTapsRequired", .int(Int(node.number("numberOfTapsRequired") ?? 1)))]))
            number("numberOfTapsRequired", 1)
            number("numberOfTouchesRequired", 1)
        case "UILongPressGestureRecognizer":
            object["UILongPressGestureRecognizer._imp"] = .object(NibObject("UITapRecognizer", [("UITapRecognizer.numberOfTapsRequired", .int(Int(node.number("numberOfTapsRequired") ?? 0)))]))
            object["UILongPressGestureRecognizer.minimumPressDuration"] = .float(node.number("minimumPressDuration") ?? 0.5)
            object["UILongPressGestureRecognizer.allowableMovement"] = .float(node.number("allowableMovement") ?? 10)
            number("numberOfTouchesRequired", 1)
        case "UIPanGestureRecognizer":
            number("minimumNumberOfTouches", 1)
            if node["maximumNumberOfTouches"] != nil { number("maximumNumberOfTouches", 1) }
        case "UISwipeGestureRecognizer":
            number("numberOfTouchesRequired", 1)
            set("direction", .number(["right": 1, "left": 2, "up": 4, "down": 8][node["direction"] ?? "right"] ?? 1), on: object, in: nib)
        case "UIScreenEdgePanGestureRecognizer":
            set("edges", .number(["top": 1, "left": 2, "bottom": 4, "right": 8].reduce(0) { (node.child(for: "edges") ?? node).isOn($1.key) ? $0 | $1.value : $0 }), on: object, in: nib)
        default: break
        }
        for name in ["cancelsTouchesInView", "delaysTouchesBegan", "delaysTouchesEnded", "enabled"] { if let value = node[name] { set(name, .number(value == "YES" ? 1 : 0), on: object, in: nib) } }
        common(node, object, in: nib)
        return object
    }

    // MARK: Layout

    private func constraint(_ node: MarkupNode, on view: NibObject, in nib: Nib) -> NibObject {
        let object = NibObject("NSLayoutConstraint")
        setClass(object, node)
        register(object, node.id, in: nib)
        common(node, object, in: nib)
        let constant = node.number("constant") ?? (node.isOn("symbolic") ? 8 : 0)
        afterwards { [self] in
            func item(_ id: String?, _ attribute: String?) -> (NibObject?, String?) {
                guard let id else { return (view, attribute) }
                if let guide = legacyGuides[id] {
                    // The bottom of the top guide is the top of the safe area.
                    return (safeArea(of: guide.view, in: nib), attribute == "bottom" || attribute == "top" ? (guide.isBottom ? "bottom" : "top") : attribute)
                }
                if let guide = scrollGuides[id], let scroll = made[guide.view] {
                    // Edges tied to a scroll view already mean the edges of what it scrolls, and its width is the visible width.
                    let isSize = attribute == "width" || attribute == "height"
                    if guide.isFrame == isSize { return (scroll, attribute) }
                    return (scrollGuide(guide.view, isFrame: guide.isFrame, scroll, in: nib), attribute)
                }
                if let guide = guides[id] { return (attach(guide, in: nib), attribute) }
                return (find(id, from: nib), attribute)
            }
            func number(_ attribute: String?) -> Int { attribute.flatMap { InterfaceNames.attributes[$0] } ?? 0 }
            func older(_ number: Int) -> Int { number < 13 ? number : number < 19 ? [1, 2, 3, 4, 5, 6][number - 13] : number - 10 }
            let first = item(node["firstItem"], node["firstAttribute"])
            object["NSFirstItem"] = .object(first.0 ?? view)
            object["NSFirstAttributeV2"] = .int(number(first.1))
            object["NSFirstAttribute"] = .int(older(number(first.1)))
            if node["secondItem"] != nil {
                let second = item(node["secondItem"], node["secondAttribute"])
                object["NSSecondItem"] = second.0.map { .object($0) }
                object["NSSecondAttributeV2"] = .int(number(second.1))
                object["NSSecondAttribute"] = .int(older(number(second.1)))
            }
            if let relation = ["lessThanOrEqual": -1, "greaterThanOrEqual": 1][node["relation"] ?? ""] { object["NSRelation"] = .int(relation) }
            if constant != 0 { (object["NSConstantV2"], object["NSConstant"]) = (.double(constant), .double(constant)) }
            if let text = node["multiplier"] {
                let parts = text.split(whereSeparator: { $0 == ":" || $0 == "/" }).compactMap { Double($0) }
                let multiplier = parts.count == 2 && parts[1] != 0 ? parts[0] / parts[1] : parts.first ?? 1
                if multiplier != 1, multiplier != 0 { object["NSMultiplier"] = .double(multiplier) }
            }
            if let priority = node.number("priority"), priority != 1000 { object["NSPriority"] = .int(Int(priority)) }
            object["NSShouldBeArchived"] = .bool(true)
            if node.isOn("symbolic") { object["NSSymbolicConstant"] = .text("NSSpace") }
            object["NSLayoutIdentifier"] = node["identifier"].map { .text($0) }
        }
        // Different spacing for some screen sizes.
        let sizes = node.all("variation").filter { $0["key"] != "default" }
        if !sizes.isEmpty {
            func record(_ traits: NibObject, _ constant: Double) -> NibObject {
                NibObject("_UIAttributeTraitStorageRecord", [("UITraitCollection", .object(traits)), ("UIValue", .object(NibObject("_NSLayoutConstraintConstant", [("UISymbolicConstant", .null), ("UINumericConstant", .double(constant))])))])
            }
            let records = sizes.compactMap { size -> NibObject? in size.number("constant").map { record(Self.traits(size["key"] ?? ""), $0) } }
            if !records.isEmpty {
                nib.traits.append(NibObject("_UIAttributeTraitStorage", [("UIObject", .object(object)), ("UIKeyPath", .text("encodedConstant")), ("UIRecords", .list(records + [record(NibObject("UITraitCollection"), constant)], type: "NSMutableArray"))]))
                nib.traitDescendants.append(object)
            }
        }
        return object
    }

    /// Turns "heightClass=regular-widthClass=compact" into what iOS checks for.
    static func traits(_ key: String) -> NibObject {
        let object = NibObject("UITraitCollection")
        for part in key.split(separator: "-") {
            let pair = part.split(separator: "=")
            guard pair.count == 2, let size = ["compact": 1, "regular": 2][String(pair[1])] else { continue }
            object["UITraitCollectionBuiltinTrait-_UITraitName" + (pair[0] == "widthClass" ? "HorizontalSizeClass" : "VerticalSizeClass")] = .int(size)
        }
        return object
    }

    private func layoutGuide(_ node: MarkupNode, of object: NibObject, in nib: Nib) {
        switch node["key"] {
        case "safeArea": guides[node.id] = object
        case "contentLayoutGuide", "frameLayoutGuide": if let id = made.first(where: { $0.value === object })?.key { scrollGuides[node.id] = (id, node["key"] == "frameLayoutGuide") }
        case "keyboard", "keyboardLayoutGuide":
            guides[node.id] = object
            note("layouts that follow the keyboard")
        default: note("the layout guide \(node["key"] ?? "")")
        }
    }

    private func safeArea(of view: String, in nib: Nib) -> NibObject? { made[view].map { attach($0, in: nib) } }

    /// The safe area of a view, added to the view the first time that a constraint uses it.
    private func attach(_ view: NibObject, in nib: Nib) -> NibObject {
        if case .object(let list)? = view["UIViewLayoutGuides"], let known = list.items.first { return known }
        let guide = layoutGuide("UIViewSafeAreaLayoutGuide", of: view, isArchived: true)
        guide["UILayoutGuideSystemConstraints"] = .list([("top", 3), ("left", 1), ("bottom", 4), ("right", 2)].map { side, number in
            let isFar = side == "bottom" || side == "right", (first, second) = isFar ? (view, guide) : (guide, view)
            return NibObject("NSLayoutConstraint", [
                ("NSFirstItem", .object(first)), ("NSFirstAttributeV2", .int(number)), ("NSFirstAttribute", .int(number)),
                ("NSSecondItem", .object(second)), ("NSSecondAttributeV2", .int(number)), ("NSSecondAttribute", .int(number)),
                ("NSShouldBeArchived", .bool(false)), ("NSLayoutIdentifier", .text("UIViewSafeAreaLayoutGuide-" + side)),
            ])
        })
        view["UIViewLayoutGuides"] = .list([guide], type: "NSMutableArray")
        nib.objects.append(guide)
        return guide
    }

    private func layoutGuide(_ name: String, of view: NibObject, isArchived: Bool) -> NibObject {
        NibObject("UILayoutGuide", [
            ("UILayoutGuideOwningView", .object(view)), ("UILayoutGuideIdentifier", .text(name)), ("UILayoutGuideOwningViewIsLocked", .bool(true)),
            ("UILayoutGuideShouldBeArchived", .bool(isArchived)), ("UILayoutGuideAllowsNegativeDimensions", .bool(isArchived)),
        ])
    }

    private func scrollGuide(_ id: String, isFrame: Bool, _ scroll: NibObject, in nib: Nib) -> NibObject {
        let key = (isFrame ? "frame " : "content ") + id
        if let known = madeScrollGuides[key], nib.objects.contains(where: { $0 === known }) { return known }
        let name = isFrame ? "UIScrollView-frameLayoutGuide" : "UIScrollView-contentLayoutGuide"
        let guide = layoutGuide(name, of: scroll, isArchived: false)
        madeScrollGuides[key] = guide
        nib.objects.append(guide)
        return guide
    }

    /// Works out which parts of a view an iPhone held upright leaves out, from the most general rule to the most specific.
    private func variations(of node: MarkupNode, _ object: NibObject, in nib: Nib) -> Set<String> {
        let sizes = ["default", "widthClass=compact", "heightClass=regular", "heightClass=regular-widthClass=compact"], all = node.all("variation")
        var excluded: Set<String> = []
        for size in sizes {
            for mask in all.filter({ $0["key"] == size }).flatMap({ $0.all("mask") }) {
                excluded.formUnion(mask.all("exclude").compactMap { $0["reference"] })
                excluded.subtract(mask.all("include").compactMap { $0["reference"] })
            }
        }
        if all.contains(where: { !sizes.contains($0["key"] ?? "") && (!$0.children.isEmpty || $0.attributes.count > 1) }) { note("different layouts for iPad or landscape") }
        return excluded
    }
}
