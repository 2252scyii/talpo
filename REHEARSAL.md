# Pointer feedback

The AppKit card uses StageShow’s freeform drag and in-place content changes as references. Position follows the pointer directly. The instruction and transcript have separate text layouts and share one rounded surface. The surface is anchored to its nearest corner so screen-edge handling stays stable.

Run bash test.sh to exercise the gesture controller and render the native transition. To keep a contact sheet, compile Sources/Art.swift, Sources/HUD.swift and Tests/Motion.swift together with swiftc and run the executable in a scratch folder. The nine frames cover a short phrase, a multiline transcript, the field instruction, the reverse transition and dismissal.

The 210 ms hover transition changes both dimensions, the fill and the active text. A reversal starts at the current frame. No separate tooltip or draggable icon appears. After a click, the whole surface scales toward that click over 190 ms. Reduce Motion uses immediate changes. The controller retains the original transcript independently of the view, including when the preview is truncated.

The gesture checks use isolated fields and test data. The motion check captures the app’s own view only. Third-party editors can expose different accessibility information.
