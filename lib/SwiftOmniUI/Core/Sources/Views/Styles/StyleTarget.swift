// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// A control a style can be written for, and every control that is one.
// Design: docs/design/views/styles.md#what-can-be-styled

/// A control a style can be written for: one that declares the node type a
/// style targets.
public protocol StyleTarget: VisualElement {
    /// The node type a style for this control targets.
    static var styleNodeType: NodeType { get }
}

extension Text: StyleTarget { public static var styleNodeType: NodeType { TextContract.nodeType } }
extension Button: StyleTarget { public static var styleNodeType: NodeType { ButtonContract.nodeType } }
extension TextField: StyleTarget { public static var styleNodeType: NodeType { TextFieldContract.nodeType } }
extension TextEditor: StyleTarget { public static var styleNodeType: NodeType { TextEditorContract.nodeType } }
extension Picker: StyleTarget { public static var styleNodeType: NodeType { PickerContract.nodeType } }
extension DatePicker: StyleTarget { public static var styleNodeType: NodeType { DatePickerContract.nodeType } }
extension TimePicker: StyleTarget { public static var styleNodeType: NodeType { TimePickerContract.nodeType } }
extension Switch: StyleTarget { public static var styleNodeType: NodeType { SwitchContract.nodeType } }
extension CheckBox: StyleTarget { public static var styleNodeType: NodeType { CheckBoxContract.nodeType } }
extension RadioButton: StyleTarget { public static var styleNodeType: NodeType { RadioButtonContract.nodeType } }
extension Slider: StyleTarget { public static var styleNodeType: NodeType { SliderContract.nodeType } }
extension Stepper: StyleTarget { public static var styleNodeType: NodeType { StepperContract.nodeType } }
extension SearchField: StyleTarget { public static var styleNodeType: NodeType { SearchFieldContract.nodeType } }
extension ActivityIndicator: StyleTarget { public static var styleNodeType: NodeType { ActivityIndicatorContract.nodeType } }
extension ProgressBar: StyleTarget { public static var styleNodeType: NodeType { ProgressBarContract.nodeType } }
extension Image: StyleTarget { public static var styleNodeType: NodeType { ImageContract.nodeType } }
extension ColorPicker: StyleTarget { public static var styleNodeType: NodeType { ColorPickerContract.nodeType } }
extension Grid: StyleTarget { public static var styleNodeType: NodeType { GridContract.nodeType } }
extension ScrollView: StyleTarget { public static var styleNodeType: NodeType { ScrollViewContract.nodeType } }
extension VStack: StyleTarget { public static var styleNodeType: NodeType { VStackContract.nodeType } }
extension HStack: StyleTarget { public static var styleNodeType: NodeType { HStackContract.nodeType } }
extension ZStack: StyleTarget { public static var styleNodeType: NodeType { ZStackContract.nodeType } }
extension Rectangle: StyleTarget { public static var styleNodeType: NodeType { RectangleContract.nodeType } }
extension Ellipse: StyleTarget { public static var styleNodeType: NodeType { EllipseContract.nodeType } }
extension Line: StyleTarget { public static var styleNodeType: NodeType { LineContract.nodeType } }
extension Path: StyleTarget { public static var styleNodeType: NodeType { PathContract.nodeType } }
extension Polygon: StyleTarget { public static var styleNodeType: NodeType { PolygonContract.nodeType } }
extension Polyline: StyleTarget { public static var styleNodeType: NodeType { PolylineContract.nodeType } }
extension Canvas: StyleTarget { public static var styleNodeType: NodeType { CanvasContract.nodeType } }
extension PositionIndicator: StyleTarget { public static var styleNodeType: NodeType { PositionIndicatorContract.nodeType } }
extension WebView: StyleTarget { public static var styleNodeType: NodeType { WebViewContract.nodeType } }
extension Map: StyleTarget { public static var styleNodeType: NodeType { MapContract.nodeType } }
extension TitleBar: StyleTarget { public static var styleNodeType: NodeType { TitleBarContract.nodeType } }
