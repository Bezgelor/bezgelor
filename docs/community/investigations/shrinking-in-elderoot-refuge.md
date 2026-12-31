# Shrinking in Elderoot Refuge

A player reported that every player and NPC in Elderoot Refuge kept getting smaller as they moved, and sent a
screenshot.

**Result: the people in the screenshot are not shrunken.** They measure about 1.65 m, which is normal for an Aurin. The
camera is about 31 m behind the player, close to its default 32 m limit, so everyone looks small. What moved the camera
that far out is not known.

![The screenshot with a height bar beside six people. In plain view: the player at 1.64 m, a guard on the path at 1.68 m and a guard on the far left at 1.67 m. Three guards standing in ferns measure at least 1.03 m, 1.30 m and 1.41 m.](images/1-measured-screenshot.jpg)

## If it happens to you

1. Scroll the mouse wheel up to zoom back in.
2. If the camera keeps drifting out, lower Camera Distance in the video options. This limits how far out it can go.
3. Check whether houses and trees shrink too, or only people. Report it with `/c bug`, and say whether you use a mouse,
   a touchpad or a controller.

## What zooming out looks like

The camera starts 10 m behind the player at login. At that distance a 1.64 m character is 198 pixels tall in a picture of
2000 x 1125. At 31 m the same character is 64 pixels tall, about a third of that.

![Animation: the camera moves from 10 m to 31 m and back. The drawn character goes from 198 to 64 pixels tall while the real height stays 1.64 m.](images/4-camera-zoom.gif)

*This is a drawing. Sizes are calculated for the game's default 50° field of view.*

## How it was measured

* **Where the player stood.** The minimap shows quest markers for Queen Myala Everstar and Victor Lazarin. Both have known
  positions, which puts the player at about (-486, -3234).
* **Where the camera was.** Five guards in the picture were matched to their known positions. At the default field of
  view, the best fit puts the camera at about (-477, -3204), 31 m behind the player.
* **How tall everyone is.** Once a person's distance from the camera is known, their size in pixels gives their real
  height.

![Map seen from above. The camera is 31 m south of the player, almost on the 32 m limit and far outside the 10 m circle where it starts. The five guards and two quest characters are marked with their coordinates.](images/3-seen-from-above.png)

## The numbers

| Who | Position (x, z) | From camera | In the picture | Real height |
|:--|:--|--:|--:|--:|
| The player | -486.3, -3233.6 | 31.3 m | 63 px | **1.64 m** |
| Guard on the path | -493.3, -3250.7 | 49.3 m | 41 px | **1.68 m** |
| Guard, far left | -517.9, -3237.6 | 43.7 m | 46 px | **1.67 m** |
| Guard, right (legs in ferns) | -475.3, -3236.9 | 31.0 m | 55 px | at least 1.41 m |
| Guard, left of path (legs in ferns) | -499.6, -3245.4 | 45.9 m | 27 px | at least 1.03 m |
| Guard, right of path (legs in ferns) | -484.3, -3260.9 | 56.1 m | 28 px | at least 1.30 m |

The game's own Aurin models are 1.59 m (male) and 1.68 m (female) without the ears. At half size, the guard on the path
would be about 20 pixels tall instead of 41.

Heights are good to about 10 cm. A field of view from 45° to 55° fits about as well as the default 50° and puts the
camera 26 to 37 m back. The two guards in plain view still measure between 1.64 and 1.69 m.

![Close-ups of the six people at the same magnification, each with a height bar. Three are visible head to toe. Ferns hide the legs of the other three.](images/2-close-ups.jpg)

## What was ruled out

* **UI scale.** The client uses this setting only to lay out windows, never on characters.
* **The server.** Nothing was found that would resize people in this area.

## What is not known

* What keeps pulling the camera out. Extra scroll steps from a mouse wheel or touchpad are the best guess, not a tested
  cause.
* Whether the second sighting, after a new login, looked the same. Only one screenshot has been measured.
* Whether hitboxes and telegraphs were wrong, as the report also says. This has not been tested.
