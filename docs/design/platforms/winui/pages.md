# Pages on WinUI

How the WinUI host presents a window's arrangement of pages - a navigation
stack, a split view, a set of tabs - as a Windows desktop application
presents its own: one chrome across the top of the window, WinUI's own
navigation pane, and the way back the mouse and the keyboard offer. SwiftOmniUI
keeps every page, the path and the selection; WinUI is given no second
navigation model to reconcile with them.

## Page-level safe bars

Top inset controls occupy a native Grid/StackPanel overlay in the existing
content row, directly beneath TitleBar, menus and tabs. They do not create an
auto row or shrink the ScrollView viewport. Local insets on every edge keep
normal layout markers, including the sidebar and trailing expert selector.

Each vertical ScrollView controls the material at its top and bottom edges.
The region stays active while the content is resting at either edge, so an
animation cannot expose a transparent frame while the scroll offset settles.
Side-by-side viewports control their own horizontal slices. A fixed bar outside
a scroll inset keeps its material.

Hosted scrolling surfaces, including native lists and composite editors, collect
their toolbar and inset rectangles in viewport coordinates. Their union drives
one Gaussian effect. In a composite editor the surface includes the gutter and
the document, while the inner scrolling control supplies the scroll position.
Content extending past an edge fades in a white tint (25% in light mode,
6% in dark mode) and a hairline along the content-facing boundary of the
joined bars. Both fade out on returning to that edge. Each edge has its own
220 ms opacity transition while the blur remains active.
The effect samples the page beneath the ScrollView with a backdrop brush and
takes the current scrolling pixels from a visual surface of the native control.
The effect draws behind the control. A complementary clip on the control's
parent suppresses its ordinary sharp drawing inside that same union. Scrolling
and horizontal transitions move the source, mask and effect together. The
material releases the surface and restores ordinary drawing when the last
requested region clears.

Inset controls keep their native drawing and input above the viewport. A
standalone fixed bar can use a backdrop brush directly. A FlyoutPresenter owns
its card's material. `ColumnAcrylic` places window toolbar regions in the
native split pane or content slot and a standalone NavigationStack uses the
window overlay. The window backdrop remains visible beneath transparent content.

The overlay's origin and width follow the visible page's native allocation,
including the NavigationSplitView detail column. Its page-sized proposal must
match the source inset's logical proposal: measuring a detail bar at full
window width would both cover the sidebar and alternate layout proposals.
Source placement queues a coalesced layout update; unchanged geometry does not
write XAML layout properties again. This layout bookkeeping never samples or
refreshes material pixels. Sheets and authored window overlays remain above
the scroll edge effect.

Only a standalone split view's uninterrupted page-root modifier chain is
promoted. A navigation stack keeps its bars inside the page viewport so they
follow its slide. Top bars elsewhere use the same local inset path as bottom
and horizontal bars, including inside popovers. Local layouts,
finite frames, clipping, side boundaries and negative spacing retain ordinary
local hosting. The mounted source keeps geometry, animation and coordinate
ancestry while native ownership changes are coalesced after layout. Old hosts
release their children before new ones attach them; weak queued layout callbacks
do nothing after release or window teardown.

The local decoration fills the reserved strip, including margins and positive
spacing, without contributing intrinsic size or changing the safe-area amount.
The drawing order is content, backdrop blur, then fixed controls. The marker is included before selecting an
inset's cached layout plan. Hidden markers contribute no region; hiding a
background never changes the bar's safe-area or intrinsic sizing.

`hiddenSafeBarBackground(_:)`, available on Windows and Linux, hides only the
native SafeBar backing. Apply it after `safeAreaInset` or on a containing subtree;
the nearest explicit value wins. Windows omits each local/promoted bar's Acrylic
surface. GTK keeps hidden-background bars local rather than adding them to the
painted native toolbar. Content, explicit authored backgrounds and safe-area
contributions remain intact.

Inset sizing observes modifier order. A bar outside a fixed frame adds to the
frame's reported extent; an outer frame constrains the combined base and bar.
Both native hosts measure that combined extent before arranging the remaining
safe region. The material itself remains a drawing decoration.

A bar whose root is a ScrollView still needs intrinsic thickness. Along the
inset's axis, its uninterrupted frame chain measures the document and applies
the authored frame limits, rather than reporting a zero-sized viewport.
Safe-area padding inside that chain contributes to the bar's natural size.
The base scroller and the bar's scroll document keep ordinary viewport sizing;
this rule is independent of native promotion and shared with GTK. Thus a
standalone top bar containing a capped scroller remains visible using the
same local overlay path as bottom and horizontal bars.

## The window's chrome

The visible page's `windowBackground` paints the native root behind the entire
client area; removing it restores the system backdrop. A composed page can
supply that colour around its navigation arrangement. The default system
backdrop is `MicaBackdrop`, including after ordinary window-trait updates.
An explicit translucency request selects `DesktopAcrylicBackdrop`; removing that
request restores Mica. The in-app material above scrolling content samples the
application visuals behind each bar. An explicit opaque page/root
background remains opaque.

`toolbarBackground(.automatic, for: .windowToolbar)` leaves the native
title bar clear until a viewport scrolls underneath it. Each column uses its
own viewport and the page's existing background can continue beneath the
caption buttons. `.hidden` leaves the title bar clear through scrolling.
`.visible` keeps the material present. An authored title-bar brush still
supplies the background when the toolbar requests it.

Hiding `.windowToolbar` removes the XAML title bar and its layout row. Content
then reaches the window's top edge, beneath Windows' native caption buttons,
whose resting backgrounds are transparent. The default caption drag strip is
cleared so it does not intercept controls along that edge. Showing the toolbar
again reattaches the same native title bar and restores its height.

A window has one chrome: WinUI's `TitleBar`, across the top of a window
whose content extends under its title bar, over a Mica backdrop by default, as
Windows' own applications stand. The renderer composes it again from what
the window shows after every render, and after every change the user makes
that the application may not render for - a tab chosen, the sidebar shown:

- the title of the page that names the window, on the chrome and to the
  system - the visible page, but tabs on a stack name it by their own title,
  else by the page beneath ([the window's chrome](../../host/pages.md#the-windows-chrome));
- the resolved `navigationSubtitle` is written to the same native
  `TitleBar.Subtitle` property, and cleared when it becomes empty or absent.
  WinUI owns its placement and compact-mode visibility;
- the way back is the chrome's own back button, while the visible stack's
  top page can go back;
- a split view adds the chrome's pane toggle, which shows and hides its
  sidebar;
- the visible page's actions stand on a command bar at the chrome's trailing
  side, in their priority's order, those it places in overflow behind the
  bar's own "more"; an action with a picture shows the picture alone - the
  first of the files its name stands for that the application's pictures
  hold ([pictures](controls.md#pictures)), or the Fluent glyph its name is -
  its words naming it to Narrator and in its tip. A `Button` an item carries
  with a picture or words - a `Toggle` of `.button` style is one - is the
  bar's own `AppBarToggleButton`, momentary until it wears `isOn`: the
  picture in its icon slot, the words its label, or its tip when it has a
  picture, WinUI's own look throughout. A view of the author's stands in an
  `AppBarElementContainer`, a `Menu` as the view's menu button with the menu
  as its flyout;
- the page's title view stands at the chrome's centre, where an application
  puts its search;
- an authored `TitleBar` adds its leading, centre and trailing content, and
  the bars' colours paint the chrome; with no colour written for what stands
  on it, the chrome takes the dark color scheme on a dark band and the light one on
  a light band ([words on a painted
  band](../../host/layout.md#words-on-a-painted-band)), its title, its
  buttons and its commands alike - the window's own caption buttons keep
  Windows' colours;
- the visible page's menus stand on a menu bar beneath the chrome
  ([menus](#menus)).

TitleBar, its command bars, the menu bar and the tab row have transparent default
fills, so their controls draw above the shared window material. Authored
title-bar colours still win. Caption buttons remain Windows-owned: normal and
inactive backgrounds are transparent; native hover/pressed behaviour, including
the close button's red hover, remains intact.

A page that hides its navigation bar puts neither the way back nor its
actions on the chrome.

WinUI's `TitleBar` keeps a column at each edge for the window's own buttons,
as wide as the window's insets - which it takes in pixels as though they were
DIPs (microsoft-ui-xaml #10344): at 200% the actions stand a caption's width
short of the bar's end. The relay caps each column at the inset over the
window's scale, whenever the bar is loaded or changes size; a column WinUI
sizes right stays as it is. The title bar's local
`TitleBarMinDragRegionWidth` resource sets the gap between the trailing
toolbar and caption buttons to 8 DIPs instead of WinUI's default 48.

## A navigation stack

A navigation stack shows its top page across its whole frame; the pages below
are kept by their elements and held by no view, so each keeps what it showed
for when the user comes back to it. Its bar is the window's chrome.

The layout panel hosts pages in a clipped native `Grid`. One XAML storyboard
slides the incoming and outgoing page hosts together: a push enters from the
right and exits left, while a pop reverses both directions (mirrored for RTL).
The hosts own these transforms independently of authored page transforms.
Initial presentation and reduced-motion navigation replace the page without a slide.

The toolbar updates when the navigation frame accepts the new page. Its native
title and subtitle update without sliding, in columns the system can use to drag
the window. Added and removed commands fade, and retained commands keep their
native controls.

The navigation's clipped viewport extends vertically by inherited unsafe
outsets so scrolling content can draw beneath the window chrome. Its
rectangular clips change with the allocation. Native XAML layout owns the
page allocation and Swift applies the inherited safe area once. The
SplitView receives the same extended vertical allocation, including its pane
and content presenters. Page safe-area coordinates are converted from this
extended frame once. Multi-child layout containers forward outsets to children
touching an edge; ordinary leaves and explicitly clipped subtrees do not gain
an outside viewport. Initial/terminal document padding still reserves each bar.

Swift's path owns the navigation history. The viewport retains both native
subtrees until its storyboard completes. Removed pages register a native
departure with the shared mounted tree, keeping their display lists and children
alive until that completion releases them. Completion is dispatched outside
XAML layout, and presentation identities keep an interrupted transition from
releasing a revived page. Pages still in the path only leave the native viewport;
they remain mounted. Each native page host supplies proposal and placement. The page
has a `nativeLayoutOwner`,
so its native measurement reports its real size instead of zero. The outer
panel queries intrinsic size but does not arrange that same page a second
time. This keeps wrapped text on the width allocated by the native page.
Safe-area context is resolved from the outer panel at the page's allocation.

## The way back

The way back is the chrome's back button, the mouse's back button, Alt+Left
and the Back key - each the window's, as Windows applications offer it - and
it pops the visible stack's top page.

## A split view

A split view uses WinUI's `SplitView`, with the sidebar in its leading pane.
From 1008 DIPs it stands inline; below that it overlays the content and the
native light-dismiss interaction closes it. There is no NavigationView item
rail or template row to replace: each column receives the full finite height.

A three-column split nests a trailing `SplitView` inside the outer content.
Its pane holds the auxiliary detail; its content holds the flexible middle
column. The trailing split stays inline. A detail width of zero removes that
native column, and `.detailOnly` hides the middle column so detail takes the
remaining room. Page identities and business navigation state stay in Swift.

The always-open trailing split uses a two-column template with a flexible
content column and a pane bound directly to `OpenPaneLength`. The default
`OpenInlineRight` storyboard temporarily restores left-pane column widths
when that property changes, causing an incorrect intermediate content width.
The outer sidebar keeps the system template for adaptation and light dismiss.
Width changes discard Swift proposal caches; the native property change
already invalidates XAML measurement and must not schedule a duplicate pass.

Both pane boundaries use native `Thumb` drag capture. A transparent template
keeps the grip invisible in every state. The grip overlays the pane's edge,
contributes no desired size or column width, and uses the native horizontal
resize cursor on hover and during pointer capture. Minimum/ideal/maximum
bounds choose the initial pane width and constrain resizing; unchanged bounds
do not overwrite the user's width. Content minimum/maximum constrain the
remaining column. Native ownership is tracked by pane, toolbar, and content
slot. Only changed slots release their children, before any moved page is
attached to its new owner. Replacing detail content leaves the unchanged
sidebar and its ScrollPresenter attached. Native column configuration
is coalesced outside MeasureOverride/ArrangeOverride.

Whether the sidebar shows follows the binding and native pane events. The
first wide room opens an automatic presentation once. An explicit sidebar
binding or non-automatic column visibility owns the first frame too; `false`
and `.doubleColumn` do not briefly open before the application closes them.
The known initial client width selects Inline/Overlay before activation;
detached configuration at ActualWidth zero does not select another mode.

The declared sidebar state is committed directly to `IsPaneOpen`. Native
Measure and Arrange select the real column allocations; there is no second
window-wide layout before visibility, nor a separate committed-open state.
Lazy rows are requested through that native allocation's normal viewport and
patch acknowledgement. A drawing clip does not retire layout rows. There are
no PaneOpened/PaneClosed repair passes or completion callbacks.

A native page's safe region uses its Arrange offset relative to the split,
accumulated from `ActualOffset`, with its native layout extent. Render and
composition translations belong to presentation and cannot consume safe width.
The shared page path includes every visible column for appearance/disappearance.

## A native arrangement

Native SplitViews measure their own columns at the finite room supplied by the
parent. Swift measures the outer split before arrangement and reports that
result; it never measures a content page at the whole window width or calls
Measure from Arrange. Changes of content or column width invalidate the native
measurement without rebuilding page trees.

## Tabs

A tabbed view's tabs are a `SelectorBar`. The first tabbed view down the
visible page path - through stacks and split views' details - gives its tabs
to the window: they stand across the window beneath its chrome, or across a
split view's detail, beside the sidebar and never over it. Any other tabbed
view - in a sidebar, in a tab of another, inside content - shows its tabs in a
row of its own above its page. Choosing a tab is the user choosing it: the
pages hear it, then the selection's state, and the chrome follows at once.

## A page's phases

A page hears its phases as the host layer tells them ([a page's
phases](../../host/pages.md#a-pages-phases)); WinUI supplies the tab the user
chose and whether the navigation view's pane shows, which the layer reads to
know what an arrangement shows.

## The modal stack

The pages a window's modal stack presents stand over everything the window
shows, as WinUI presents a dialog: each on a card over a veil across the
whole window - the chrome and the tabs too - the last on top. The card is a
dialog's own - its background, outline and corners, no wider than a dialog
and clear of the window's edges - with the presented page's title above the
page, and it enters as a dialog enters. The veil takes every click meant for
what is beneath, and the keyboard goes round inside the top card.

What the user sees is the top sheet, else the window's arrangement: when that
changes, the page that stops showing hears it and then the one that starts,
as a move. Escape takes the top sheet away, and so does the window's way back
while a sheet shows, once the sheet's own stack has no page to go back to;
the window is told how many sheets remain.

## The window's overlay

What a window lays over everything it shows - the inspector docked in it -
stands where the page stands, beneath the chrome, over the page and over
every sheet, whichever came first. It has no background of its own, so a
click beside what it holds goes on to the page or the sheet under it. It and
the sheets are layers of the window, not the content of a row: the chrome and
the menu bar standing again, as a page's menus come and go, leave both where
they are. The window takes the overlay out when it no longer describes it.

## Menus

A view's `Menu` trigger is a native Button with a two-column Grid: the label
receives the remaining finite content width and the chevron takes an Auto
column. This lets a label's flexible frame and alignment operate inside a
wide form row instead of centring a natural-width StackPanel. The columns
have a 2 DIP gap in content and a 6 DIP gap in the toolbar; hiding the
indicator also removes the gap. Popup entries remain native MenuFlyout items.
The flyout uses BottomEdgeAlignedLeft (Right for RTL): widening the trigger's
frame must not move the popup to the centre of a form row. WinUI still handles
screen-edge fallback and keyboard/focus behaviour.

The visible page's menus stand on WinUI's `MenuBar` in a row of the window
beneath its chrome, above the window's tabs - each menu one of the bar's,
its entries within it - while the page has any; a page with none leaves no
row. The bar is written again only when what it draws changes: a render that
changes nothing on it leaves the bar, and a menu open on it, as they are.

A view's context menu is WinUI's `MenuFlyout` on the view: a right click and a
long press open it where the user asked, and on a view that holds the
keyboard, the menu key and Shift+F10 too. Its items
are `MenuFlyoutItem`s, its separators `MenuFlyoutSeparator`s and its submenus
`MenuFlyoutSubItem`s, one level inside another as the tree nests them; an
entry that cannot be chosen is shown dimmed. The host hands the relay the
menu flat - an item, a separator, a submenu opening and closing, each with its
caption - and hears a choice by the item's place among the items, submenus'
included; the item's own handler runs. A bar's menus are written the same
way. Any entry the tree changes, adds or
removes gives the view its menu again, and a menu with no entries is none.

A menu standing open over the pointer holds the hover of the layer it opens
above, as every popup the user sees stand over the pointer does ([a popup over
the pointer](input.md#a-popup-over-the-pointer)); what stands in the menu - its
own cards, where the pointer is - hears the pointer's own exits. A bar's own
menus do not: they stand at the window's edge, away from what a popup could
cover. A split view's sidebar does not either - it opens beside the pointer and
takes no hover from what it leaves behind.

A view-labeled Menu requests its root content through the native flyout's
Opening event. MenuFlyoutSubItem has no separate public Opening event; WinUI
creates its submenu presenter during expansion. The disabled Text placeholder's
native Loaded event requests that visible level, including keyboard and UI
Automation expansion. Initial focus in the main menu does not request unopened
descendants. Each request mounts only that level, and repeated requests keep its existing state.
Updates reuse the MenuFlyout and match submenu controls by mounted element
number, retaining an expanded parent while its contents arrive. The relay
receives these numbers alongside the existing flat menu entries.

`.buttonStyle(.plain)` reaches Menu triggers directly or through a container.
It clears the native background, border and padding and supplies transparent
hover, pressed and disabled resources; switching to automatic restores the
native menu-style choice.

A stack with a menu is hit across its bounds, as a listening one is
([listening](input.md#listening)): a right click anywhere across it opens the
menu, not only on its children.
