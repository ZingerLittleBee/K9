import AppKit
import ObjectiveC

@MainActor
enum K9FocusRings {
    private static var isInstalled = false

    static func install() {
        guard !isInstalled else { return }
        isInstalled = true

        let viewClasses: [AnyClass] = [
            NSView.self,
            NSControl.self,
            NSTextField.self,
            NSSecureTextField.self,
            NSSearchField.self,
            NSButton.self,
            NSPopUpButton.self,
            NSStepper.self,
            NSSegmentedControl.self,
            NSSwitch.self,
            NSComboBox.self,
            NSScrollView.self,
            NSTextView.self,
            NSTableView.self,
            NSOutlineView.self
        ]

        let viewFocusRingTypeImp = class_getInstanceMethod(NSView.self, #selector(getter: NSView.k9_focusRingType)).map(method_getImplementation)
        let viewMaskBoundsImp = class_getInstanceMethod(NSView.self, #selector(getter: NSView.k9_focusRingMaskBounds)).map(method_getImplementation)
        let viewDrawMaskImp = class_getInstanceMethod(NSView.self, #selector(NSView.k9_drawFocusRingMask)).map(method_getImplementation)
        let viewDefaultFocusRingTypeImp = class_getClassMethod(NSView.self, #selector(getter: NSView.k9_defaultFocusRingType)).map(method_getImplementation)

        for cls in viewClasses {
            replaceInstanceMethod(on: cls, selector: #selector(getter: NSView.focusRingType), with: viewFocusRingTypeImp)
            replaceInstanceMethod(on: cls, selector: #selector(getter: NSView.focusRingMaskBounds), with: viewMaskBoundsImp)
            replaceInstanceMethod(on: cls, selector: #selector(NSView.drawFocusRingMask), with: viewDrawMaskImp)
            replaceClassMethod(on: cls, selector: #selector(getter: NSView.defaultFocusRingType), with: viewDefaultFocusRingTypeImp)
        }

        let cellClasses: [AnyClass] = [
            NSCell.self,
            NSActionCell.self,
            NSTextFieldCell.self,
            NSSecureTextFieldCell.self,
            NSSearchFieldCell.self,
            NSButtonCell.self,
            NSPopUpButtonCell.self,
            NSStepperCell.self,
            NSSegmentedCell.self,
            NSComboBoxCell.self
        ]

        let cellFocusRingTypeImp = class_getInstanceMethod(NSCell.self, #selector(getter: NSCell.k9_focusRingType)).map(method_getImplementation)
        let cellMaskBoundsImp = class_getInstanceMethod(NSCell.self, #selector(NSCell.k9_focusRingMaskBounds(forFrame:in:))).map(method_getImplementation)
        let cellDrawMaskImp = class_getInstanceMethod(NSCell.self, #selector(NSCell.k9_drawFocusRingMask(withFrame:in:))).map(method_getImplementation)
        let cellDefaultFocusRingTypeImp = class_getClassMethod(NSCell.self, #selector(getter: NSCell.k9_defaultFocusRingType)).map(method_getImplementation)

        for cls in cellClasses {
            replaceInstanceMethod(on: cls, selector: #selector(getter: NSCell.focusRingType), with: cellFocusRingTypeImp)
            replaceInstanceMethod(on: cls, selector: #selector(NSCell.focusRingMaskBounds(forFrame:in:)), with: cellMaskBoundsImp)
            replaceInstanceMethod(on: cls, selector: #selector(NSCell.drawFocusRingMask(withFrame:in:)), with: cellDrawMaskImp)
            replaceClassMethod(on: cls, selector: #selector(getter: NSCell.defaultFocusRingType), with: cellDefaultFocusRingTypeImp)
        }
    }

    private static func replaceInstanceMethod(on cls: AnyClass, selector: Selector, with imp: IMP?) {
        guard let imp, let method = class_getInstanceMethod(cls, selector) else { return }
        if let superCls = class_getSuperclass(cls), class_getInstanceMethod(superCls, selector) == method {
            return
        }
        method_setImplementation(method, imp)
    }

    private static func replaceClassMethod(on cls: AnyClass, selector: Selector, with imp: IMP?) {
        guard let imp, let method = class_getClassMethod(cls, selector) else { return }
        if let superCls = class_getSuperclass(cls), class_getClassMethod(superCls, selector) == method {
            return
        }
        method_setImplementation(method, imp)
    }
}

extension NSView {
    @objc dynamic var k9_focusRingType: NSFocusRingType {
        .none
    }

    @objc dynamic class var k9_defaultFocusRingType: NSFocusRingType {
        .none
    }

    @objc dynamic var k9_focusRingMaskBounds: NSRect {
        .zero
    }

    @objc dynamic func k9_drawFocusRingMask() {}
}

extension NSCell {
    @objc dynamic var k9_focusRingType: NSFocusRingType {
        .none
    }

    @objc dynamic class var k9_defaultFocusRingType: NSFocusRingType {
        .none
    }

    @objc dynamic func k9_focusRingMaskBounds(forFrame cellFrame: NSRect, in controlView: NSView) -> NSRect {
        .zero
    }

    @objc dynamic func k9_drawFocusRingMask(withFrame cellFrame: NSRect, in controlView: NSView) {}
}
