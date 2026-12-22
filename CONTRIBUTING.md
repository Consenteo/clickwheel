# Contributing

Thanks for helping. Small, focused pull requests are the easiest to review.

    script/build.sh debug      # makes build/Clickwheel.app
    swift test

## Where things are

| | |
| --- | --- |
| `Wheel.swift` | Turns fingers into clicks: angles, swipes, lists, the play queue. No UI, fully tested |
| `Pod.swift` | What the player knows and every menu it shows |
| `Device.swift` | The render, the light on it, and all mouse, trackpad and keyboard input |
| `LCD.swift` | Everything on the screen, in units of a 320 x 240 display |
| `SpotifySource.swift`, `AppleMusic.swift`, `FilesSource.swift`, `DemoSource.swift` | The music sources |
| `blender/ipod.py` | The model, its materials and its light |

## Add a colour

You need [Blender](https://www.blender.org) 5 with `blender` on your path. The scripts render on the GPU with Metal.

1. Add a line to `FINISHES` in `blender/ipod.py`.
2. Add the name and a swatch colour to `Finish` in `Pod.swift`.
3. Run `script/render.sh yourcolour`. It takes about a minute and puts the layers in `Resources/`.

## Add a music source

Implement `MusicSource` in `Model.swift` and add a case to `SourceKind`. `DemoSource.swift` is the shortest complete example, and `AppleEvents.swift` helps with any scriptable Mac app.

## See your change

`--demo` runs with an invented library. `--sandbox` keeps test runs away from your own settings.
`script/shoot.sh` drives the app and saves a picture at every `mark`:

    script/shoot.sh shots "select,down:2,select,mark:artists,quit" --demo

`TestScript.swift` lists every step it understands. Please add a picture to pull requests that change how something looks, and use the demo library so no real album covers end up in the repository.

## README pictures

`WORK=renders script/render.sh` keeps a `.blend` of every colour, and `blender/hero.py` builds the studio shots from them. `script/record.swift` films the window.
