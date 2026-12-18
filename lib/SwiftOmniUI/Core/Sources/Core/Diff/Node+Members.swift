//
//  Node+Members.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

extension InlinePropMap {
    mutating func write<Owner: Contract, Held: HostRepresentable>(
        _ property: ElementProperty<Owner, Held>,
        _ value: Held
    ) {
        self[property.token] = value.propValue
    }

    mutating func describe<Owner: Contract, Held: HostRepresentable>(
        _ property: ElementProperty<Owner, Held>,
        _ value: Held?
    ) {
        self[property.token] = value?.propValue
    }
}

extension [Prop: PropValue] {
    /// Writes one member's value into this map - a node's properties, or what
    /// a session keeps for the node it describes.
    mutating func write<Owner: Contract, Held: HostRepresentable>(
        _ property: ElementProperty<Owner, Held>,
        _ value: Held
    ) {
        self[property.token] = value.propValue
    }

    /// Writes one member's value into this map, or leaves the member
    /// undescribed where there is none - a setting taken as optional, whose
    /// absence the host reads as its own default.
    mutating func describe<Owner: Contract, Held: HostRepresentable>(
        _ property: ElementProperty<Owner, Held>,
        _ value: Held?
    ) {
        self[property.token] = value?.propValue
    }
}

extension Node {
    /// Disabled conditions accumulate. A false condition never re-enables an
    /// earlier modifier or an ancestor; the environment reaches composed/lazy
    /// content as well as the native element described by this node.
    mutating func disable(_ disabled: Bool) {
        props[.isEnabled] = .bool(props[.isEnabled]?.bool != false && !disabled)
        if disabled { environmentValues.isEnabled = false }
    }

    /// Native controls consume the same enabled answer as `@Environment(\.isEnabled)`.
    /// Do not put a default on every normal node.
    mutating func resolveEnabled(in values: EnvironmentValues) {
        if !values.isEnabled {
            props[.isEnabled] = .bool(false)
        }
    }

    /// Control styles are branch environments: `.buttonStyle`, `.textFieldStyle`,
    /// `.pickerStyle`, and `.listStyle` propagate down to matching controls unless
    /// the control writes its own.
    mutating func resolveControlStyle(in scope: [(key: ObjectIdentifier, object: AnyObject)]) {
        switch type {
        case .button, .menuButton:
            guard props[.buttonStyle] == nil,
                  let style = scope.last(where: { $0.key == ObjectIdentifier(ButtonStyle.self) })?.object as? ButtonStyle,
                  style.kind != .automatic
            else { return }
            props[.buttonStyle] = style.kind.propValue
        case .textField:
            guard props[.textFieldStyle] == nil,
                  let style = scope.last(where: { $0.key == ObjectIdentifier(TextFieldStyle.self) })?.object as? TextFieldStyle,
                  style.kind != .automatic
            else { return }
            props[.textFieldStyle] = style.kind.propValue
        case .picker:
            guard props[.pickerStyle] == nil,
                  let style = scope.last(where: { $0.key == ObjectIdentifier(PickerStyle.self) })?.object as? PickerStyle,
                  style.kind != .automatic
            else { return }
            props[.pickerStyle] = style.kind.propValue
        case .list:
            guard props[.listStyle] == nil,
                  let style = scope.last(where: { $0.key == ObjectIdentifier(ListStyle.self) })?.object as? ListStyle,
                  style.kind != .automatic
            else { return }
            props[.listStyle] = style.kind.propValue
        default:
            return
        }
    }

    var controlContent: Node { isFrameWrapper ? children[0].controlContent : self }

    mutating func modifyControl(_ change: (inout Node) -> Void) {
        if isFrameWrapper { children[0].modifyControl(change) }
        else { change(&self) }
    }

    mutating func modifyContent<Owner: Contract>(for owner: Owner.Type, _ change: (inout Node) -> Void) {
        let type = ObjectIdentifier(owner)
        if isFrameWrapper && type != ObjectIdentifier(ViewContract.self)
            && type != ObjectIdentifier(VisualElementContract.self)
            && type != ObjectIdentifier(PropertyContainerContract.self) {
            children[0].modifyContent(for: owner, change)
        } else {
            change(&self)
        }
    }

    /// Writes one member's value into this node - what a modifier setting
    /// several members at once writes through, where `setValue` cannot chain.
    @_spi(Host) public mutating func write<Owner: Contract, Value: HostRepresentable>(
        _ property: ElementProperty<Owner, Value>,
        _ value: Value
    ) {
        modifyContent(for: Owner.self) { $0.props.write(property, value) }
    }

    /// A control member is direct; a container passes it to later content.
    mutating func writeOrInherit<Owner: Contract, Value: HostRepresentable>(
        _ property: ElementProperty<Owner, Value>, _ value: Value
    ) {
        modifyContent(for: Owner.self) { node in
            let owner = ObjectIdentifier(Owner.self)
            if LibraryContracts.wornByType[node.type]?.contains(owner) == true {
                node.props.write(property, value)
            } else {
                node.writeInherited(property, value)
            }
        }
    }

    /// Writes one member's value into this node, or leaves the member
    /// undescribed where there is none - a setting a modifier takes as
    /// optional, whose absence the host reads as its own default.
    mutating func describe<Owner: Contract, Value: HostRepresentable>(
        _ property: ElementProperty<Owner, Value>,
        _ value: Value?
    ) {
        props.describe(property, value)
    }

    /// Writes one member's value here and on every element below wearing its
    /// contract - what an inheriting modifier writes, the way `.controlSize`
    /// reaches a `ProgressView`'s bar inside it. An element that names the
    /// member itself keeps its own, the way SwiftUI's inherited modifiers
    /// lose to an explicit one.
    mutating func writeInherited<Owner: Contract, Value: HostRepresentable>(
        _ property: ElementProperty<Owner, Value>,
        _ value: Value
    ) {
        inherit(property.token, member: InheritedMember(
            owner: ObjectIdentifier(Owner.self), value: value.propValue))
    }

    mutating func inherit(_ property: Prop, member: InheritedMember) {
        var member = member
        let mergesAttributes = property == .fontAttributes && member.owner == ObjectIdentifier(FontElementContract.self)
        if mergesAttributes {
            let incoming = FontAttributes(propValue: member.value) ?? .none
            let pending = inheritedMembers[property].flatMap { FontAttributes(propValue: $0.value) } ?? .none
            let own = props[property].flatMap(FontAttributes.init(propValue:)) ?? .none
            member = InheritedMember(owner: member.owner, value: own.union(pending).union(incoming).propValue)
        }
        if hasExplicitFontBasis, member.owner == ObjectIdentifier(FontElementContract.self),
           property == .fontSize || property == .fontTextStyle || property == .fontFamily {
            return
        }
        guard inheritedMembers[property] == nil || (mergesAttributes && inheritedMembers[property] != member) else { return }
        inheritedMembers[property] = member
        if !member.isDefault, LibraryContracts.wornByType[type]?.contains(member.owner) == true,
           props[property] == nil || mergesAttributes {
            props[property] = member.value
        }
        for index in children.indices {
            children[index].inherit(property, member: member)
        }
    }

    // Design: docs/design/types/brushes.md#foreground-fill
    mutating func writeForeground(_ brush: Brush, textIsExplicit: Bool = false) {
        inherit(.fill, member: InheritedMember(
            owner: ObjectIdentifier(ShapeContract.self), value: brush.propValue, isDefault: true))
        if let color = brush.firstColor {
            if textIsExplicit { writeOrInherit(TextStyleElementContract.foregroundStyle, color) }
            else { writeInherited(TextStyleElementContract.foregroundStyle, color) }
        }
    }

    private static let shapeNodeTypes: Set<NodeType> = Set(
        LibraryContracts.wornByType.compactMap { type, contracts in
            contracts.contains(ObjectIdentifier(ShapeContract.self)) ? type : nil
        }
    )

    mutating func resolveShapeFill() {
        guard Self.shapeNodeTypes.contains(type) else { return }
        if props[.fill] != nil || props[.stroke] != nil || props[.strokeBorder] != nil { return }
        let resolved = inheritedMembers[.fill]?.value ?? Brush.solidColor(.primary).propValue
        if strokeBorderUsesForeground {
            props[.strokeBorder] = resolved
        } else if strokeUsesForeground {
            props[.stroke] = resolved
        } else {
            props[.fill] = resolved
        }
    }
}
