import Foundation
import CellBase

enum SkeletonElementParameterValueKind {
    case bool
    case double
    case string
    /// A Button payload: bool, tall, tekst or JSON (the same value types the web inspector writes).
    case payload
}

enum SkeletonElementParameterKey: String, CaseIterable, Identifiable {
    case text
    case endpoint
    case keypath
    case kind
    case spec
    case name
    case type
    case resizable
    case scaledToFit
    case width
    case valueKeypath
    case stateKeypath
    case actionKeypath
    case helperText
    case acceptedContentTypes
    case sourceKeypath
    case targetKeypath
    case placeholder
    case topic
    case filterTypes
    case selectionMode
    case selectionValueKeypath
    case selectionStateKeypath
    case selectionActionKeypath
    case activationActionKeypath
    case selectionPayloadMode
    case allowsEmptySelection
    case optionLabelKeypath
    case label
    case payload
    case payloadKeypath
    case axis
    case spacing
    case padding
    case isOn
    case allowsMultiple
    case supportsDrop
    case uploadMode

    var id: String { rawValue }
    var title: String { rawValue }

    var valueKind: SkeletonElementParameterValueKind {
        switch self {
        case .resizable, .scaledToFit, .allowsEmptySelection, .isOn, .allowsMultiple, .supportsDrop:
            return .bool
        case .width, .spacing, .padding:
            return .double
        case .payload:
            return .payload
        default:
            return .string
        }
    }

    func isSet(on element: SkeletonElement) -> Bool {
        switch self {
        case .text:
            switch element {
            case .Text(let text): return text.text != nil
            case .TextField(let textField): return textField.text != nil
            case .TextArea(let textArea): return textArea.text != nil
            default: return false
            }
        case .payload:
            if case .Button(let button) = element { return button.payload != nil }
            return false
        case .payloadKeypath:
            if case .Button(let button) = element { return button.payloadKeypath != nil }
            return false
        case .endpoint:
            switch element {
            case .Text(let text): return text.url != nil
            case .Image(let image): return image.url != nil
            case .Button(let button): return button.url != nil
            default: return false
            }
        case .keypath:
            switch element {
            case .Text(let text): return text.keypath != nil
            case .List(let list): return list.keypath != nil
            case .Picker(let picker): return picker.keypath != nil
            case .Visualization(let visualization): return visualization.keypath != nil
            case .Reference, .Button, .Toggle:
                return true
            default:
                return false
            }
        case .kind:
            if case .Visualization(let visualization) = element {
                return visualization.kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            }
            return false
        case .spec:
            if case .Visualization(let visualization) = element {
                return visualization.spec != nil
            }
            return false
        case .name:
            if case .Image(let image) = element { return image.name != nil }
            return false
        case .type:
            if case .Image(let image) = element { return image.type != nil }
            return false
        case .resizable:
            if case .Image(let image) = element { return image.resizable }
            return false
        case .scaledToFit:
            switch element {
            case .Image(let image): return image.scaledToFit
            case .Reference(let reference): return reference.scaledToFit
            default: return false
            }
        case .width:
            if case .Spacer(let spacer) = element { return spacer.width != nil }
            return false
        case .valueKeypath:
            if case .FileUpload(let fileUpload) = element { return fileUpload.valueKeypath != nil }
            return false
        case .stateKeypath:
            switch element {
            case .FileUpload(let fileUpload): return fileUpload.stateKeypath != nil
            case .Visualization(let visualization): return visualization.stateKeypath != nil
            default: return false
            }
        case .actionKeypath:
            switch element {
            case .FileUpload(let fileUpload): return fileUpload.actionKeypath != nil
            case .Visualization(let visualization): return visualization.actionKeypath != nil
            default: return false
            }
        case .helperText:
            if case .FileUpload(let fileUpload) = element { return fileUpload.helperText != nil }
            return false
        case .acceptedContentTypes:
            if case .FileUpload(let fileUpload) = element { return !(fileUpload.acceptedContentTypes ?? []).isEmpty }
            return false
        case .sourceKeypath:
            switch element {
            case .TextField(let textField): return textField.sourceKeypath != nil
            case .TextArea(let textArea): return textArea.sourceKeypath != nil
            default: return false
            }
        case .targetKeypath:
            switch element {
            case .TextField(let textField): return textField.targetKeypath != nil
            case .TextArea(let textArea): return textArea.targetKeypath != nil
            default: return false
            }
        case .placeholder:
            switch element {
            case .TextField(let textField): return textField.placeholder != nil
            case .TextArea(let textArea): return textArea.placeholder != nil
            case .Picker(let picker): return picker.placeholder != nil
            default: return false
            }
        case .topic:
            switch element {
            case .List(let list): return list.topic != nil
            case .Reference: return true
            default: return false
            }
        case .filterTypes:
            switch element {
            case .List(let list): return !(list.filterTypes ?? []).isEmpty
            case .Reference(let reference): return !(reference.filterTypes ?? []).isEmpty
            default: return false
            }
        case .selectionMode:
            if case .List(let list) = element { return list.selectionMode != nil }
            return false
        case .selectionValueKeypath:
            switch element {
            case .List(let list): return list.selectionValueKeypath != nil
            case .Picker(let picker): return picker.selectionValueKeypath != nil
            default: return false
            }
        case .selectionStateKeypath:
            switch element {
            case .List(let list): return list.selectionStateKeypath != nil
            case .Picker(let picker): return picker.selectionStateKeypath != nil
            default: return false
            }
        case .selectionActionKeypath:
            switch element {
            case .List(let list): return list.selectionActionKeypath != nil
            case .Picker(let picker): return picker.selectionActionKeypath != nil
            default: return false
            }
        case .activationActionKeypath:
            if case .List(let list) = element { return list.activationActionKeypath != nil }
            return false
        case .selectionPayloadMode:
            switch element {
            case .List(let list): return list.selectionPayloadMode != nil
            case .Picker(let picker): return picker.selectionPayloadMode != nil
            default: return false
            }
        case .allowsEmptySelection:
            switch element {
            case .List(let list): return list.allowsEmptySelection != nil
            case .Picker(let picker): return picker.allowsEmptySelection != nil
            default: return false
            }
        case .optionLabelKeypath:
            if case .Picker(let picker) = element { return picker.optionLabelKeypath != nil }
            return false
        case .label:
            switch element {
            case .Button, .Toggle:
                return true
            case .Picker(let picker):
                return picker.label != nil
            case .FileUpload(let fileUpload):
                return fileUpload.title != nil
            default:
                return false
            }
        case .axis:
            if case .ScrollView(let scrollView) = element { return scrollView.axis != nil }
            return false
        case .spacing:
            if case .Grid(let grid) = element { return grid.spacing != nil }
            return false
        case .padding:
            switch element {
            case .Image(let image): return image.padding != nil
            case .Reference(let reference): return reference.padding != nil
            default: return false
            }
        case .isOn:
            if case .Toggle(let toggle) = element { return toggle.isOn }
            return false
        case .allowsMultiple:
            if case .FileUpload(let fileUpload) = element { return fileUpload.allowsMultiple == true }
            return false
        case .supportsDrop:
            if case .FileUpload(let fileUpload) = element { return fileUpload.supportsDrop == true }
            return false
        case .uploadMode:
            if case .FileUpload(let fileUpload) = element { return fileUpload.uploadMode != nil }
            return false
        }
    }

    func canRemove(on element: SkeletonElement) -> Bool {
        switch self {
        case .keypath:
            switch element {
            case .Reference, .Button, .Toggle:
                return false
            default:
                return true
            }
        case .kind:
            return false
        case .spec:
            return true
        case .topic:
            switch element {
            case .Reference:
                return false
            default:
                return true
            }
        case .label:
            switch element {
            case .Button, .Toggle:
                return false
            default:
                return true
            }
        default:
            return true
        }
    }

    func boolValue(on element: SkeletonElement) -> Bool? {
        switch self {
        case .resizable:
            if case .Image(let image) = element { return image.resizable }
            return nil
        case .scaledToFit:
            switch element {
            case .Image(let image): return image.scaledToFit
            case .Reference(let reference): return reference.scaledToFit
            default: return nil
            }
        case .isOn:
            if case .Toggle(let toggle) = element { return toggle.isOn }
            return nil
        case .allowsEmptySelection:
            switch element {
            case .List(let list): return list.allowsEmptySelection
            case .Picker(let picker): return picker.allowsEmptySelection
            default: return nil
            }
        case .allowsMultiple:
            if case .FileUpload(let fileUpload) = element { return fileUpload.allowsMultiple }
            return nil
        case .supportsDrop:
            if case .FileUpload(let fileUpload) = element { return fileUpload.supportsDrop }
            return nil
        default:
            return nil
        }
    }

    func textValue(on element: SkeletonElement) -> String? {
        switch self {
        case .text:
            switch element {
            case .Text(let text): return text.text
            case .TextField(let textField): return textField.text
            case .TextArea(let textArea): return textArea.text
            default: return nil
            }
        case .payload:
            if case .Button(let button) = element, let payload = button.payload {
                return SkeletonPayloadEditing.draftText(for: payload)
            }
            return nil
        case .payloadKeypath:
            if case .Button(let button) = element { return button.payloadKeypath }
            return nil
        case .endpoint:
            switch element {
            case .Text(let text): return text.url?.absoluteString
            case .Image(let image): return image.url?.absoluteString
            case .Button(let button): return button.url
            default: return nil
            }
        case .keypath:
            switch element {
            case .Text(let text): return text.keypath
            case .List(let list): return list.keypath
            case .Picker(let picker): return picker.keypath
            case .Visualization(let visualization): return visualization.keypath
            case .Reference(let reference): return reference.keypath
            case .Button(let button): return button.keypath
            case .Toggle(let toggle): return toggle.keypath
            default: return nil
            }
        case .kind:
            if case .Visualization(let visualization) = element { return visualization.kind }
            return nil
        case .spec:
            if case .Visualization(let visualization) = element {
                return Self.formattedSpecString(visualization.spec)
            }
            return nil
        case .name:
            if case .Image(let image) = element { return image.name }
            return nil
        case .type:
            if case .Image(let image) = element { return image.type }
            return nil
        case .width:
            if case .Spacer(let spacer) = element { return spacer.width.map { "\($0)" } }
            return nil
        case .valueKeypath:
            if case .FileUpload(let fileUpload) = element { return fileUpload.valueKeypath }
            return nil
        case .stateKeypath:
            switch element {
            case .FileUpload(let fileUpload): return fileUpload.stateKeypath
            case .Visualization(let visualization): return visualization.stateKeypath
            default: return nil
            }
        case .actionKeypath:
            switch element {
            case .FileUpload(let fileUpload): return fileUpload.actionKeypath
            case .Visualization(let visualization): return visualization.actionKeypath
            default: return nil
            }
        case .helperText:
            if case .FileUpload(let fileUpload) = element { return fileUpload.helperText }
            return nil
        case .acceptedContentTypes:
            if case .FileUpload(let fileUpload) = element { return fileUpload.acceptedContentTypes?.joined(separator: ", ") }
            return nil
        case .sourceKeypath:
            switch element {
            case .TextField(let textField): return textField.sourceKeypath
            case .TextArea(let textArea): return textArea.sourceKeypath
            default: return nil
            }
        case .targetKeypath:
            switch element {
            case .TextField(let textField): return textField.targetKeypath
            case .TextArea(let textArea): return textArea.targetKeypath
            default: return nil
            }
        case .placeholder:
            switch element {
            case .TextField(let textField): return textField.placeholder
            case .TextArea(let textArea): return textArea.placeholder
            case .Picker(let picker): return picker.placeholder
            default: return nil
            }
        case .topic:
            switch element {
            case .List(let list): return list.topic
            case .Reference(let reference): return reference.topic
            default: return nil
            }
        case .filterTypes:
            switch element {
            case .List(let list): return list.filterTypes?.joined(separator: ", ")
            case .Reference(let reference): return reference.filterTypes?.joined(separator: ", ")
            default: return nil
            }
        case .selectionMode:
            if case .List(let list) = element { return list.selectionMode?.rawValue }
            return nil
        case .selectionValueKeypath:
            switch element {
            case .List(let list): return list.selectionValueKeypath
            case .Picker(let picker): return picker.selectionValueKeypath
            default: return nil
            }
        case .selectionStateKeypath:
            switch element {
            case .List(let list): return list.selectionStateKeypath
            case .Picker(let picker): return picker.selectionStateKeypath
            default: return nil
            }
        case .selectionActionKeypath:
            switch element {
            case .List(let list): return list.selectionActionKeypath
            case .Picker(let picker): return picker.selectionActionKeypath
            default: return nil
            }
        case .activationActionKeypath:
            if case .List(let list) = element { return list.activationActionKeypath }
            return nil
        case .selectionPayloadMode:
            switch element {
            case .List(let list): return list.selectionPayloadMode?.rawValue
            case .Picker(let picker): return picker.selectionPayloadMode?.rawValue
            default: return nil
            }
        case .optionLabelKeypath:
            if case .Picker(let picker) = element { return picker.optionLabelKeypath }
            return nil
        case .label:
            switch element {
            case .Button(let button): return button.label
            case .Toggle(let toggle): return toggle.label
            case .Picker(let picker): return picker.label
            case .FileUpload(let fileUpload): return fileUpload.title
            default: return nil
            }
        case .uploadMode:
            if case .FileUpload(let fileUpload) = element { return fileUpload.uploadMode }
            return nil
        case .axis:
            if case .ScrollView(let scrollView) = element { return scrollView.axis }
            return nil
        case .spacing:
            if case .Grid(let grid) = element { return grid.spacing.map { "\($0)" } }
            return nil
        case .padding:
            switch element {
            case .Image(let image): return image.padding.map { "\($0)" }
            case .Reference(let reference): return reference.padding.map { "\($0)" }
            default: return nil
            }
        case .resizable, .scaledToFit, .allowsEmptySelection, .isOn, .allowsMultiple, .supportsDrop:
            return nil
        }
    }

    func setDefault(on element: inout SkeletonElement) {
        switch self {
        case .text:
            _ = set(string: "New text", on: &element)
        case .payload:
            set(payload: .bool(true), on: &element)
        case .payloadKeypath:
            _ = set(string: "id", on: &element)
        case .endpoint:
            _ = set(string: "cell:///Porthole", on: &element)
        case .keypath:
            if case .Visualization = element {
                _ = set(string: "visualization.data", on: &element)
            } else {
                _ = set(string: "value", on: &element)
            }
        case .kind:
            _ = set(string: "table", on: &element)
        case .spec:
            if case .Visualization = element {
                _ = set(string: "{\n  \"rows\": []\n}", on: &element)
            }
        case .name:
            _ = set(string: "image", on: &element)
        case .type:
            _ = set(string: "png", on: &element)
        case .sourceKeypath:
            _ = set(string: "input.value", on: &element)
        case .targetKeypath:
            _ = set(string: "input.value", on: &element)
        case .placeholder:
            _ = set(string: "Input", on: &element)
        case .topic:
            _ = set(string: "default", on: &element)
        case .filterTypes:
            _ = set(string: "content", on: &element)
        case .selectionMode:
            _ = set(string: "single", on: &element)
        case .selectionValueKeypath:
            _ = set(string: "id", on: &element)
        case .selectionStateKeypath:
            _ = set(string: "selection.value", on: &element)
        case .selectionActionKeypath:
            _ = set(string: "selection.set", on: &element)
        case .activationActionKeypath:
            _ = set(string: "selection.open", on: &element)
        case .selectionPayloadMode:
            _ = set(string: "item", on: &element)
        case .optionLabelKeypath:
            _ = set(string: "label", on: &element)
        case .label:
            _ = set(string: "Label", on: &element)
        case .axis:
            _ = set(string: "vertical", on: &element)
        case .width:
            set(double: 16, on: &element)
        case .valueKeypath:
            _ = set(string: "attachments.current", on: &element)
        case .stateKeypath:
            if case .Visualization = element {
                _ = set(string: "visualization.selection", on: &element)
            } else {
                _ = set(string: "attachments.state", on: &element)
            }
        case .actionKeypath:
            if case .Visualization = element {
                _ = set(string: "visualization.select", on: &element)
            } else {
                _ = set(string: "attachments.upload", on: &element)
            }
        case .helperText:
            _ = set(string: "Selected files are sent to the target cell action.", on: &element)
        case .acceptedContentTypes:
            _ = set(string: "public.item", on: &element)
        case .spacing:
            set(double: 8, on: &element)
        case .padding:
            set(double: 0, on: &element)
        case .resizable, .scaledToFit, .allowsEmptySelection, .isOn, .allowsMultiple, .supportsDrop:
            set(bool: true, on: &element)
        case .uploadMode:
            _ = set(string: "base64", on: &element)
        }
    }

    func clear(on element: inout SkeletonElement) {
        switch self {
        case .text:
            switch element {
            case .Text(var text):
                text.text = nil
                element = .Text(text)
            case .TextField(var textField):
                textField.text = nil
                element = .TextField(textField)
            case .TextArea(var textArea):
                textArea.text = nil
                element = .TextArea(textArea)
            default:
                break
            }
        case .payload:
            set(payload: nil, on: &element)
        case .payloadKeypath:
            if case .Button(var button) = element {
                button.payloadKeypath = nil
                element = .Button(button)
            }
        case .endpoint:
            switch element {
            case .Text(var text):
                text.url = nil
                element = .Text(text)
            case .Image(var image):
                image.url = nil
                element = .Image(image)
            case .Button(var button):
                button.url = nil
                element = .Button(button)
            default:
                break
            }
        case .keypath:
            switch element {
            case .Text(var text):
                text.keypath = nil
                element = .Text(text)
            case .List(var list):
                list.keypath = nil
                element = .List(list)
            case .Picker(var picker):
                picker.keypath = nil
                element = .Picker(picker)
            case .Visualization(var visualization):
                visualization.keypath = nil
                element = .Visualization(visualization)
            default:
                break
            }
        case .kind:
            break
        case .spec:
            if case .Visualization(var visualization) = element {
                visualization.spec = nil
                element = .Visualization(visualization)
            }
        case .name:
            if case .Image(var image) = element {
                image.name = nil
                element = .Image(image)
            }
        case .type:
            if case .Image(var image) = element {
                image.type = nil
                element = .Image(image)
            }
        case .resizable:
            set(bool: false, on: &element)
        case .scaledToFit:
            set(bool: false, on: &element)
        case .width:
            if case .Spacer(var spacer) = element {
                spacer.width = nil
                element = .Spacer(spacer)
            }
        case .valueKeypath:
            if case .FileUpload(var fileUpload) = element {
                fileUpload.valueKeypath = nil
                element = .FileUpload(fileUpload)
            }
        case .stateKeypath:
            switch element {
            case .FileUpload(var fileUpload):
                fileUpload.stateKeypath = nil
                element = .FileUpload(fileUpload)
            case .Visualization(var visualization):
                visualization.stateKeypath = nil
                element = .Visualization(visualization)
            default:
                break
            }
        case .actionKeypath:
            switch element {
            case .FileUpload(var fileUpload):
                fileUpload.actionKeypath = nil
                element = .FileUpload(fileUpload)
            case .Visualization(var visualization):
                visualization.actionKeypath = nil
                element = .Visualization(visualization)
            default:
                break
            }
        case .helperText:
            if case .FileUpload(var fileUpload) = element {
                fileUpload.helperText = nil
                element = .FileUpload(fileUpload)
            }
        case .acceptedContentTypes:
            if case .FileUpload(var fileUpload) = element {
                fileUpload.acceptedContentTypes = nil
                element = .FileUpload(fileUpload)
            }
        case .sourceKeypath:
            switch element {
            case .TextField(var textField):
                textField.sourceKeypath = nil
                element = .TextField(textField)
            case .TextArea(var textArea):
                textArea.sourceKeypath = nil
                element = .TextArea(textArea)
            default:
                break
            }
        case .targetKeypath:
            switch element {
            case .TextField(var textField):
                textField.targetKeypath = nil
                element = .TextField(textField)
            case .TextArea(var textArea):
                textArea.targetKeypath = nil
                element = .TextArea(textArea)
            default:
                break
            }
        case .placeholder:
            switch element {
            case .TextField(var textField):
                textField.placeholder = nil
                element = .TextField(textField)
            case .TextArea(var textArea):
                textArea.placeholder = nil
                element = .TextArea(textArea)
            case .Picker(var picker):
                picker.placeholder = nil
                element = .Picker(picker)
            default:
                break
            }
        case .topic:
            if case .List(var list) = element {
                list.topic = nil
                element = .List(list)
            }
        case .filterTypes:
            switch element {
            case .List(var list):
                list.filterTypes = nil
                element = .List(list)
            case .Reference(var reference):
                reference.filterTypes = nil
                element = .Reference(reference)
            default:
                break
            }
        case .selectionMode:
            if case .List(var list) = element {
                list.selectionMode = nil
                element = .List(list)
            }
        case .selectionValueKeypath:
            switch element {
            case .List(var list):
                list.selectionValueKeypath = nil
                element = .List(list)
            case .Picker(var picker):
                picker.selectionValueKeypath = nil
                element = .Picker(picker)
            default:
                break
            }
        case .selectionStateKeypath:
            switch element {
            case .List(var list):
                list.selectionStateKeypath = nil
                element = .List(list)
            case .Picker(var picker):
                picker.selectionStateKeypath = nil
                element = .Picker(picker)
            default:
                break
            }
        case .selectionActionKeypath:
            switch element {
            case .List(var list):
                list.selectionActionKeypath = nil
                element = .List(list)
            case .Picker(var picker):
                picker.selectionActionKeypath = nil
                element = .Picker(picker)
            default:
                break
            }
        case .activationActionKeypath:
            if case .List(var list) = element {
                list.activationActionKeypath = nil
                element = .List(list)
            }
        case .selectionPayloadMode:
            switch element {
            case .List(var list):
                list.selectionPayloadMode = nil
                element = .List(list)
            case .Picker(var picker):
                picker.selectionPayloadMode = nil
                element = .Picker(picker)
            default:
                break
            }
        case .allowsEmptySelection:
            switch element {
            case .List(var list):
                list.allowsEmptySelection = nil
                element = .List(list)
            case .Picker(var picker):
                picker.allowsEmptySelection = nil
                element = .Picker(picker)
            default:
                break
            }
        case .optionLabelKeypath:
            if case .Picker(var picker) = element {
                picker.optionLabelKeypath = nil
                element = .Picker(picker)
            }
        case .label:
            break
        case .axis:
            if case .ScrollView(var scrollView) = element {
                scrollView.axis = nil
                element = .ScrollView(scrollView)
            }
        case .spacing:
            if case .Grid(var grid) = element {
                grid.spacing = nil
                element = .Grid(grid)
            }
        case .padding:
            switch element {
            case .Image(var image):
                image.padding = nil
                element = .Image(image)
            case .Reference(var reference):
                reference.padding = nil
                element = .Reference(reference)
            default:
                break
            }
        case .isOn:
            set(bool: false, on: &element)
        case .allowsMultiple, .supportsDrop:
            set(bool: false, on: &element)
        case .uploadMode:
            if case .FileUpload(var fileUpload) = element {
                fileUpload.uploadMode = nil
                element = .FileUpload(fileUpload)
            }
        }
    }

    func set(bool value: Bool, on element: inout SkeletonElement) {
        switch self {
        case .resizable:
            if case .Image(var image) = element {
                image.resizable = value
                element = .Image(image)
            }
        case .scaledToFit:
            switch element {
            case .Image(var image):
                image.scaledToFit = value
                element = .Image(image)
            case .Reference(var reference):
                reference.scaledToFit = value
                element = .Reference(reference)
            default:
                break
            }
        case .isOn:
            if case .Toggle(var toggle) = element {
                toggle.isOn = value
                element = .Toggle(toggle)
            }
        case .allowsEmptySelection:
            switch element {
            case .List(var list):
                list.allowsEmptySelection = value
                element = .List(list)
            case .Picker(var picker):
                picker.allowsEmptySelection = value
                element = .Picker(picker)
            default:
                break
            }
        case .allowsMultiple:
            if case .FileUpload(var fileUpload) = element {
                fileUpload.allowsMultiple = value
                element = .FileUpload(fileUpload)
            }
        case .supportsDrop:
            if case .FileUpload(var fileUpload) = element {
                fileUpload.supportsDrop = value
                element = .FileUpload(fileUpload)
            }
        default:
            break
        }
    }

    func set(double value: Double, on element: inout SkeletonElement) {
        switch self {
        case .width:
            if case .Spacer(var spacer) = element {
                spacer.width = value
                element = .Spacer(spacer)
            }
        case .spacing:
            if case .Grid(var grid) = element {
                grid.spacing = value
                element = .Grid(grid)
            }
        case .padding:
            switch element {
            case .Image(var image):
                image.padding = value
                element = .Image(image)
            case .Reference(var reference):
                reference.padding = value
                element = .Reference(reference)
            default:
                break
            }
        default:
            break
        }
    }

    /// The Button payload as a value, or nil when the element has none.
    func payloadValue(on element: SkeletonElement) -> ValueType? {
        guard self == .payload, case .Button(let button) = element else { return nil }
        return button.payload
    }

    /// Writes (or with nil removes) a Button payload. Returns false for other elements.
    @discardableResult
    func set(payload value: ValueType?, on element: inout SkeletonElement) -> Bool {
        guard self == .payload, case .Button(var button) = element else { return false }
        button.payload = value
        element = .Button(button)
        return true
    }

    @discardableResult
    func set(string value: String, on element: inout SkeletonElement) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)

        switch self {
        case .text:
            switch element {
            case .Text(var text):
                text.text = trimmed.isEmpty ? nil : trimmed
                element = .Text(text)
                return true
            case .TextField(var textField):
                textField.text = trimmed.isEmpty ? nil : trimmed
                element = .TextField(textField)
                return true
            case .TextArea(var textArea):
                textArea.text = trimmed.isEmpty ? nil : trimmed
                element = .TextArea(textArea)
                return true
            default:
                return false
            }
        case .payload:
            // The payload is typed; the inspector writes it through set(payload:).
            return false
        case .payloadKeypath:
            if case .Button(var button) = element {
                button.payloadKeypath = trimmed.isEmpty ? nil : trimmed
                element = .Button(button)
                return true
            }
            return false
        case .endpoint:
            switch element {
            case .Text(var text):
                if trimmed.isEmpty {
                    text.url = nil
                } else if let url = URL(string: trimmed) {
                    text.url = url
                } else {
                    return false
                }
                element = .Text(text)
                return true
            case .Image(var image):
                if trimmed.isEmpty {
                    image.url = nil
                } else if let url = URL(string: trimmed) {
                    image.url = url
                } else {
                    return false
                }
                element = .Image(image)
                return true
            case .Button(var button):
                button.url = trimmed.isEmpty ? nil : trimmed
                element = .Button(button)
                return true
            default:
                return false
            }
        case .keypath:
            switch element {
            case .Text(var text):
                text.keypath = trimmed.isEmpty ? nil : trimmed
                element = .Text(text)
                return true
            case .List(var list):
                list.keypath = trimmed.isEmpty ? nil : trimmed
                element = .List(list)
                return true
            case .Picker(var picker):
                picker.keypath = trimmed.isEmpty ? nil : trimmed
                element = .Picker(picker)
                return true
            case .Visualization(var visualization):
                visualization.keypath = trimmed.isEmpty ? nil : trimmed
                element = .Visualization(visualization)
                return true
            case .Reference(var reference):
                reference.keypath = trimmed
                element = .Reference(reference)
                return true
            case .Button(var button):
                button.keypath = trimmed
                element = .Button(button)
                return true
            case .Toggle(var toggle):
                toggle.keypath = trimmed
                element = .Toggle(toggle)
                return true
            default:
                return false
            }
        case .kind:
            if case .Visualization(var visualization) = element {
                guard trimmed.isEmpty == false else {
                    return false
                }
                visualization.kind = trimmed
                element = .Visualization(visualization)
                return true
            }
            return false
        case .spec:
            if case .Visualization(var visualization) = element {
                if trimmed.isEmpty {
                    visualization.spec = nil
                    element = .Visualization(visualization)
                    return true
                }
                guard let spec = Self.parseSpecValueType(from: trimmed) else {
                    return false
                }
                visualization.spec = spec
                element = .Visualization(visualization)
                return true
            }
            return false
        case .name:
            if case .Image(var image) = element {
                image.name = trimmed.isEmpty ? nil : trimmed
                element = .Image(image)
                return true
            }
            return false
        case .type:
            if case .Image(var image) = element {
                image.type = trimmed.isEmpty ? nil : trimmed
                element = .Image(image)
                return true
            }
            return false
        case .valueKeypath:
            if case .FileUpload(var fileUpload) = element {
                fileUpload.valueKeypath = trimmed.isEmpty ? nil : trimmed
                element = .FileUpload(fileUpload)
                return true
            }
            return false
        case .stateKeypath:
            switch element {
            case .FileUpload(var fileUpload):
                fileUpload.stateKeypath = trimmed.isEmpty ? nil : trimmed
                element = .FileUpload(fileUpload)
                return true
            case .Visualization(var visualization):
                visualization.stateKeypath = trimmed.isEmpty ? nil : trimmed
                element = .Visualization(visualization)
                return true
            default:
                return false
            }
        case .actionKeypath:
            switch element {
            case .FileUpload(var fileUpload):
                fileUpload.actionKeypath = trimmed.isEmpty ? nil : trimmed
                element = .FileUpload(fileUpload)
                return true
            case .Visualization(var visualization):
                visualization.actionKeypath = trimmed.isEmpty ? nil : trimmed
                element = .Visualization(visualization)
                return true
            default:
                return false
            }
        case .helperText:
            if case .FileUpload(var fileUpload) = element {
                fileUpload.helperText = trimmed.isEmpty ? nil : trimmed
                element = .FileUpload(fileUpload)
                return true
            }
            return false
        case .acceptedContentTypes:
            if case .FileUpload(var fileUpload) = element {
                let types = Self.parseList(trimmed)
                fileUpload.acceptedContentTypes = types.isEmpty ? nil : types
                element = .FileUpload(fileUpload)
                return true
            }
            return false
        case .sourceKeypath:
            switch element {
            case .TextField(var textField):
                textField.sourceKeypath = trimmed.isEmpty ? nil : trimmed
                element = .TextField(textField)
                return true
            case .TextArea(var textArea):
                textArea.sourceKeypath = trimmed.isEmpty ? nil : trimmed
                element = .TextArea(textArea)
                return true
            default:
                return false
            }
        case .targetKeypath:
            switch element {
            case .TextField(var textField):
                textField.targetKeypath = trimmed.isEmpty ? nil : trimmed
                element = .TextField(textField)
                return true
            case .TextArea(var textArea):
                textArea.targetKeypath = trimmed.isEmpty ? nil : trimmed
                element = .TextArea(textArea)
                return true
            default:
                return false
            }
        case .placeholder:
            switch element {
            case .TextField(var textField):
                textField.placeholder = trimmed.isEmpty ? nil : trimmed
                element = .TextField(textField)
                return true
            case .TextArea(var textArea):
                textArea.placeholder = trimmed.isEmpty ? nil : trimmed
                element = .TextArea(textArea)
                return true
            case .Picker(var picker):
                picker.placeholder = trimmed.isEmpty ? nil : trimmed
                element = .Picker(picker)
                return true
            default:
                return false
            }
        case .topic:
            switch element {
            case .List(var list):
                list.topic = trimmed.isEmpty ? nil : trimmed
                element = .List(list)
                return true
            case .Reference(var reference):
                reference.topic = trimmed
                element = .Reference(reference)
                return true
            default:
                return false
            }
        case .filterTypes:
            let types = Self.parseList(trimmed)
            switch element {
            case .List(var list):
                list.filterTypes = types.isEmpty ? nil : types
                element = .List(list)
                return true
            case .Reference(var reference):
                reference.filterTypes = types.isEmpty ? nil : types
                element = .Reference(reference)
                return true
            default:
                return false
            }
        case .selectionMode:
            if case .List(var list) = element {
                if trimmed.isEmpty {
                    list.selectionMode = nil
                } else if let mode = SkeletonListSelectionMode(rawValue: trimmed.lowercased()) {
                    list.selectionMode = mode
                } else {
                    return false
                }
                element = .List(list)
                return true
            }
            return false
        case .selectionValueKeypath:
            switch element {
            case .List(var list):
                list.selectionValueKeypath = trimmed.isEmpty ? nil : trimmed
                element = .List(list)
                return true
            case .Picker(var picker):
                picker.selectionValueKeypath = trimmed.isEmpty ? nil : trimmed
                element = .Picker(picker)
                return true
            default:
                return false
            }
        case .selectionStateKeypath:
            switch element {
            case .List(var list):
                list.selectionStateKeypath = trimmed.isEmpty ? nil : trimmed
                element = .List(list)
                return true
            case .Picker(var picker):
                picker.selectionStateKeypath = trimmed.isEmpty ? nil : trimmed
                element = .Picker(picker)
                return true
            default:
                return false
            }
        case .selectionActionKeypath:
            switch element {
            case .List(var list):
                list.selectionActionKeypath = trimmed.isEmpty ? nil : trimmed
                element = .List(list)
                return true
            case .Picker(var picker):
                picker.selectionActionKeypath = trimmed.isEmpty ? nil : trimmed
                element = .Picker(picker)
                return true
            default:
                return false
            }
        case .activationActionKeypath:
            if case .List(var list) = element {
                list.activationActionKeypath = trimmed.isEmpty ? nil : trimmed
                element = .List(list)
                return true
            }
            return false
        case .selectionPayloadMode:
            let normalized = trimmed.lowercased().replacingOccurrences(of: "-", with: "_")
            switch element {
            case .List(var list):
                if trimmed.isEmpty {
                    list.selectionPayloadMode = nil
                } else if let mode = SkeletonListSelectionPayloadMode(rawValue: normalized) {
                    list.selectionPayloadMode = mode
                } else {
                    return false
                }
                element = .List(list)
                return true
            case .Picker(var picker):
                if trimmed.isEmpty {
                    picker.selectionPayloadMode = nil
                } else if let mode = SkeletonListSelectionPayloadMode(rawValue: normalized) {
                    picker.selectionPayloadMode = mode
                } else {
                    return false
                }
                element = .Picker(picker)
                return true
            default:
                return false
            }
        case .optionLabelKeypath:
            if case .Picker(var picker) = element {
                picker.optionLabelKeypath = trimmed.isEmpty ? nil : trimmed
                element = .Picker(picker)
                return true
            }
            return false
        case .label:
            switch element {
            case .Button(var button):
                button.label = trimmed
                element = .Button(button)
                return true
            case .Toggle(var toggle):
                toggle.label = trimmed
                element = .Toggle(toggle)
                return true
            case .Picker(var picker):
                picker.label = trimmed.isEmpty ? nil : trimmed
                element = .Picker(picker)
                return true
            case .FileUpload(var fileUpload):
                fileUpload.title = trimmed.isEmpty ? nil : trimmed
                element = .FileUpload(fileUpload)
                return true
            default:
                return false
            }
        case .uploadMode:
            if case .FileUpload(var fileUpload) = element {
                fileUpload.uploadMode = trimmed.isEmpty ? nil : trimmed
                element = .FileUpload(fileUpload)
                return true
            }
            return false
        case .axis:
            if case .ScrollView(var scrollView) = element {
                scrollView.axis = trimmed.isEmpty ? nil : trimmed
                element = .ScrollView(scrollView)
                return true
            }
            return false
        case .width, .spacing, .padding, .resizable, .scaledToFit, .allowsEmptySelection, .isOn, .allowsMultiple, .supportsDrop:
            return false
        }
    }

    private static func parseList(_ text: String) -> [String] {
        text
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func formattedSpecString(_ value: ValueType?) -> String? {
        guard let value else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func parseSpecValueType(from text: String) -> ValueType? {
        guard let data = text.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(ValueType.self, from: data)
    }
}

enum SkeletonElementParameterCatalog {
    static func supportedKeys(for element: SkeletonElement?) -> [SkeletonElementParameterKey] {
        guard let element else { return [] }

        switch element {
        case .Text:
            return [.text, .endpoint, .keypath]
        case .Visualization:
            return [.kind, .keypath, .stateKeypath, .actionKeypath, .spec]
        case .TextField:
            return [.text, .sourceKeypath, .targetKeypath, .placeholder]
        case .TextArea:
            return [.text, .sourceKeypath, .targetKeypath, .placeholder]
        case .Image:
            return [.name, .endpoint, .type, .resizable, .scaledToFit, .padding]
        case .Spacer:
            return [.width]
        case .List:
            return [
                .topic,
                .keypath,
                .filterTypes,
                .selectionMode,
                .selectionValueKeypath,
                .selectionStateKeypath,
                .selectionActionKeypath,
                .activationActionKeypath,
                .selectionPayloadMode,
                .allowsEmptySelection
            ]
        case .Reference:
            return [.keypath, .topic, .filterTypes, .scaledToFit, .padding]
        case .Button:
            return [.label, .keypath, .payload, .payloadKeypath, .endpoint]
        case .ScrollView:
            return [.axis]
        case .Grid:
            return [.spacing]
        case .Toggle:
            return [.label, .keypath, .isOn]
        case .TimeInput, .DateInput:
            // The editor has no parameter fields for the temporal inputs yet (CellProtocol 07ae223);
            // they are named and carry modifiers, but their own fields are edited in JSON.
            return []
        case .Picker:
            return [
                .label,
                .placeholder,
                .keypath,
                .optionLabelKeypath,
                .selectionValueKeypath,
                .selectionStateKeypath,
                .selectionActionKeypath,
                .selectionPayloadMode,
                .allowsEmptySelection
            ]
        case .FileUpload:
            return [
                .label,
                .helperText,
                .valueKeypath,
                .stateKeypath,
                .actionKeypath,
                .acceptedContentTypes,
                .allowsMultiple,
                .supportsDrop,
                .uploadMode
            ]
        case .Tree, .ComponentSurface, .AttachmentField, .Object, .HStack, .VStack, .Divider, .Section, .ZStack, .Tabs, .NavigationBar, .Audio, .AudioQueue, .Unsupported:
            return []
        }
    }

    static func activeKeys(for element: SkeletonElement?) -> [SkeletonElementParameterKey] {
        guard let element else { return [] }
        return supportedKeys(for: element).filter { $0.isSet(on: element) }
    }

    static func addableKeys(for element: SkeletonElement?) -> [SkeletonElementParameterKey] {
        guard let element else { return [] }
        return supportedKeys(for: element).filter { !$0.isSet(on: element) }
    }
}
