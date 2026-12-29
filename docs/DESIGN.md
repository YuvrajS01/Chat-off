# How Tacitly is laid out

One set of rules for every page of the app and the landing page. Apple's Human
Interface Guidelines are the base. Where they give no number, one other system
was picked for that question, and only one, so that scales never mix.

The values live in `app/lib/ui/tokens.dart` and `app/lib/ui/theme.dart`.
`app/test/design_test.dart` fails when a page uses a value of its own.

| Question | Decided by |
| --- | --- |
| Reach, text styles, text enlargement, contrast, motion | Apple HIG |
| Space | IBM Carbon |
| Which step of the scale goes where | Atlassian |
| Window widths, one pane or two | Android and Material 3 |
| Two densities, for fingers and for a pointer | Microsoft Fluent 2 |
| A fixed side beside a fluid page | Ant Design |

## Space

**2, 4, 8, 12, 16, 24, 32, 40, 48, 64.** Nothing in between. The landing page
also uses 80, 96 and 160 from the same scale, between its parts.

- 2 to 8: inside a component, such as an icon and its label.
- 12 to 24: between components, and the padding of a card.
- 32 and up: between parts of a page.
- A group's title sits 8 above its card. Groups are 24 apart.

**One edge.** Everything outside a card starts at the page margin: 16 in a pane
up to 600 wide, 24 in a wider one. Inside a card, things start 16 further in.
Titles, search fields, cards, avatars and floating bars share that edge. Only
the highlight behind a list row reaches past it, by 8.

## Text

Size and line height. Every line height is a multiple of 4.

| Style | Fingers | Pointer | Used for |
| --- | --- | --- | --- |
| Display | 48/56 | same | one large number or a welcome |
| Large title | 34/40 | same | the welcome on a phone |
| Title | 28/36 | 20/24 | the name of a page |
| Section | 20/24 | same | dialogs and empty pages |
| Row title, message | 17/24 | 15/20 | anything people read or tap |
| Body | 15/20 | same | explanations and labels |
| Small | 13/20, 13/16 | same | notes |
| Smallest | 12/16 | same | times and tabs |

Nothing is smaller than 12. Text grows to twice its size and rows wrap to make
room. The bars at the top and bottom stop earlier, at 1.2 and 1.3, so they do
not cover the page.

## Reach and seeing

- With fingers, everything that can be tapped is at least 44 by 44. With a
  pointer, 36. Reactions under a message are the one exception, at 28 high,
  which is the least the HIG allows.
- Text has a contrast of 4.5:1, and small print and text 7:1 in high contrast.
  Switches that are off have 3:1.
- Everything that can be tapped has a name for screen readers.
- Colour is never the only sign of something.
- Those who asked for less motion get the end of a movement at once.
- One or two filled buttons on a page. The preferred one stands out by its
  style, not its size.

## Shape

- Corners: 4 for marks, 8 for thumbnails, 12 for fields, 16 for menus, 20 for
  cards and messages, 24 for windows and sheets, and fully round for buttons
  and bars.
- Icons: 12, 16, 20, 24, 32.
- Avatars: multiples of 4.

## Motion

- The smaller it is, the more it may bounce. Buttons, icons, reactions and new
  messages are `lively`, menus and notes `springy`, and pages only `glide`. The
  curves and their times are in `lib/ui/motion.dart`.
- Smooth comes before quick: most movements take about half a second. None has
  to be waited for, everything can be tapped while it moves.
- Nothing jumps, not even at the start: what is already there is pushed, never
  set to another size at once.
- What can be interrupted goes on from where it is.
- What is pulled follows the finger, and springs back when let go.
- Changing between Chats, Calls and People is the exception: short and quick, as
  it happens so often. Sliding and slow fades were tried there and felt bad.

## Windows

| Width | What changes |
| --- | --- |
| under 600 | one pane, margin 16 |
| 600 to 839 | one pane, margin 24 |
| 840 and up | two panes, if it is also at least 480 high |
| 1200 and up | room for a third pane with details |

The side is 320 wide and the rest takes what is left. Settings and other pages
to read are at most 600 wide, a chat 720, and a window over the page 560. A page
looks at the room it was given, not at the whole window.

A computer gets the pointer sizes. A tablet stays with the finger sizes however
wide it is.

## What was left out, and why

- **Ant Design's 24 columns.** They are for dashboards, where many blocks share
  a row. A chat has a list and a page, so Ant's fixed side with a fluid page
  fits, and the columns do not.
- **Atlassian's and Ant's own scales, and Fluent's in-between steps.** They
  overlap with Carbon's but are not the same. Using two would bring back the
  uneven gaps this was meant to end.
- **Material's 48 for touch.** The base is Apple's 44.
- **The looks of all six.** The greys, the typeface, the glass and the playful
  bits are Tacitly's own.

## Where it comes from

- Apple: [layout](https://developer.apple.com/design/human-interface-guidelines/layout),
  [typography](https://developer.apple.com/design/human-interface-guidelines/typography),
  [accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility),
  [buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)
- Carbon: [spacing](https://carbondesignsystem.com/elements/spacing/overview/),
  [2x grid](https://carbondesignsystem.com/elements/2x-grid/overview/)
- Atlassian: [spacing](https://atlassian.design/foundations/spacing)
- Fluent 2: [layout](https://fluent2.microsoft.design/layout)
- Ant Design: [layout](https://ant.design/docs/spec/layout)
- Android, for the Material 3 window sizes:
  [window size classes](https://developer.android.com/develop/ui/compose/layouts/adaptive/use-window-size-classes),
  [grids and units](https://developer.android.com/design/ui/mobile/guides/layout-and-content/grids-and-units)
