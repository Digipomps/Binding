# Skeleton Editor (Binding)

This page documents the in-app editor used to modify a loaded `CellConfiguration.skeleton` in Binding.

## Scope
- Edit mode works on the currently loaded skeleton (`workingCopy`) and does not mutate source config until `Apply`.
- View mode renders the committed skeleton only.

## UI layout
- The mode switch (`view` / `edit`) remains in the main window (`ContentView`).
- On macOS, editor tools are shown as three floating `NSPanel` windows:
  - `Elements` panel
  - `Components` panel
  - `Verktøy` panel (Inspektør, JSON, Hjelper)
- The floating panels are moveable, resizable, and can be positioned outside the main window.
- Panel frame positions are autosaved:
  - `SkeletonEditor.ElementsPanel`
  - `SkeletonEditor.ModifiersPanel`

## Hjelper (WP5 branch, pending app verification)

The native editor owns the working copy and undo stack. The client in
`Binding/SkeletonEditor/EditorHelper.swift` opens an isolated document in
`cell:///SkeletonEditor` on the configured catalog bridge. A remote source must
match a configured catalog. With a local source the client needs one unambiguous
catalog. Opening Hjelper sends the credential-stripped configuration to that
editor cell. Only asking or adjusting requests a model call.

- Serialize the selection with `SkeletonEditPath(indices:)` (e.g. `root.1`).
  The local selection description omits the root prefix for non-root nodes.
- Read `editor.state` after mutations. The state describes the focused document,
  which may be a different window's. Check document ID, local revision and
  proposal ID before accepting. Show the proposal separately and verify the
  accepted canonical JSON matches the preview. Keep local source metadata and
  references. Replace the skeleton once so native Undo restores the entire edit.
  Changes outside the skeleton need a different editor path.
- The existing Agreement and source write checks still govern access. Butler
  model choice uses `chatHub.onboarding.start` on the same bridge. Setup flows
  that switch Butler scripts must continue in Butler.

`BindingTests/EditorHelperParityTests.swift` uses simulated cell projections
and macOS window captures of the panel at 380 and 360 points. Export the
attachments from the result bundle and pass the PDD directory, tested Binding
SHA and `--attachments` directory to `Scripts/editor_helper_comparison.py`.
This is a panel comparison. A signed-in bridge round trip, real model call and
iOS rendering need separate evidence.

## Elements panel
- Shows a linearized tree of skeleton nodes.
- Supports:
  - Selecting an element.
  - Inserting a new element (from supported element kinds).
  - Deleting the selected node (except root).

## Inspector panel
The inspector has two sections for the selected element.

### Parameters
- Supports add/edit/delete for element fields such as:
  - `text`, `endpoint`, `name`, `keypath`, `sourceKeypath`, `targetKeypath`, `placeholder`
  - `label`, `topic`, `filterTypes`, `axis`, `spacing`, `width`, `padding`, `isOn`
  - `resizable`, `scaledToFit`
- Available parameter keys are filtered by element type.
- Invalid user input is validated and shown inline.
- Some required fields are intentionally not removable:
  - `keypath` on `Reference`, `Button`, `Toggle`
  - `label` on `Button`, `Toggle`
  - `topic` on `Reference`

### Modifiers
- Supports add/edit/delete of `SkeletonModifiers`.
- Available modifier keys are filtered by element type.
- Typed editing is supported for bool/int/double/string values.

## Editing lifecycle
- Entering edit mode initializes editor state from the rendered skeleton.
- `Undo` / `Redo` operate on the editor working copy.
- `Discard` restores the original snapshot.
- `Apply` commits the working copy and reloads the view model with updated configuration.

## Key implementation files
- `Binding/ContentView.swift`
- `Binding/SkeletonEditor/EditorState.swift`
- `Binding/SkeletonEditor/SkeletonTreeMutations.swift`
- `Binding/SkeletonEditor/SkeletonTreeQueries.swift`
- `Binding/SkeletonEditor/EditorSelectableSkeletonView.swift`
- `Binding/SkeletonEditor/SkeletonEditorPanels.swift`
- `Binding/SkeletonEditor/SkeletonEditorFloatingPanelsController.swift`
- `Binding/SkeletonEditor/SkeletonElementParameterCatalog.swift`
- `Binding/SkeletonEditor/SkeletonModifierCatalog.swift`
