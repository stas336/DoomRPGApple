# Doom RPG for Apple platforms

The Swift port in `DoomRPG/` targets Apple silicon Macs running macOS 14 or later and iPhones and iPads running iOS 17 or later. It uses SwiftUI, Core Graphics, AVFoundation, and the system zlib library. The original C sources and CMake project remain available below.

## Run the Swift app

1. Open `DoomRPG.xcodeproj` in Xcode and choose the **DoomRPG** scheme.
2. Select **My Mac**, an iOS simulator, or a connected device. For a physical device, select your development team under **Signing & Capabilities** and set a unique bundle identifier if needed.
3. Press **Run**. Choose **Import DoomRPG.zip** and select your copy of the game data archive. The app copies the archive into Application Support and keeps a separate automatic save for each archive.

The game data is supplied separately. Use the converted **DoomRPG.zip** expected by the C engine, with `intro.bsp`, the other maps, `entities.db`, `mappings.bin`, `palettes.bin`, `bitshapes.bin`, `wtexels.bin`, and `stexels.bin`. The app also reads a ZIP named `DoomRPG.zip` bundled in the `DoomRPG/` source folder at build time.

## Controls

Use the on-screen arrows to move and turn, **Use** to interact or fire, and the chevrons to change weapons. **Pass turn** lets enemies act. The keyboard uses the original bindings listed below, with **I** for inventory and **Space** as an additional action key.

The original cheat codes work in the pause menu: `3666` opens the debug menu, `3366` runs the benchmark, `43629` gives health and armor, and `4332` gives weapons and ammo.

## Music

The MIDI music plays with the GeneralUser GS SoundFont in `DoomRPG/gm.sf2`.

## Builds and releases

On an Apple silicon Mac with Xcode and Python 3, run `./build.sh test` to build for the iOS simulator and run the headless engine tests with generated data. Run `./build.sh packages` to build and verify three packages in `.build/release/`. Pass a directory to change the output location.

- `DoomRPG-iPhone.ipa` and `DoomRPG-iPad.ipa` require signing before installation.
- `DoomRPG-macOS-arm64.zip` contains the ad hoc signed native Mac app.

Run `./build.sh --help` for individual build and verification commands. Keep your local `DoomRPG/DoomRPG.zip` outside the source folder when packaging a build for distribution. Xcode bundles the archive when present.

The [Tests workflow](.github/workflows/test.yml) runs on pull requests and pushes to `main`. Successful pushes also build and upload all three packages. The [Prerelease workflow](.github/workflows/prerelease.yml) publishes those artifacts under `build-<commit SHA>` for the tested commit.

To publish a versioned release, run the [Release workflow](.github/workflows/release.yml) on `main` and enter a version such as `1.0` or `build-1.0`. It reruns the tests and builds before publishing `build-1.0`. The workflows use the built-in GitHub token.

## Port status

The Swift version implements the first-person view, turn-based combat, inventory, shops, automap, map scripts, WAV effects, and local saves. It uses a new SwiftUI interface and JSON saves. Combat, monster behavior, and special encounters follow the C sources. The original story scenes, credits, particle effects, statistics, and debug menu are included. The original campaign needs verification with the game data archive.

---

# DoomRPG-RE

![image](https://github.com/Erick194/DoomRPG-RE/assets/41172072/258e99d9-b122-4cbe-8659-2fd0f4105068)<br />
https://www.doomworld.com/forum/topic/129997

## Español
Doom RPG ingeniería inversa por [GEC]<br />
Creado por Erick Vásquez García.

Versión actual 0.2.2

Requiere CMake para crear el proyecto.<br />
Requisitos para el projecto:
  * SDL2
  * SDL2-Mixer
  * Zlib
  * FluidSynth

Configuración por defecto de las teclas.

Move Forward: Up<br />
Move Backward: Down<br />
Move Left: A<br />
Move Right: D<br />
Turn Left: Left<br />
Turn Right: Right<br />
Atk/Talk/Use: Return<br />
Next Weapon: Z<br />
Prev Weapon: X<br />
Pass Turn: C<br />
Automap: Tab<br />
Menu Open/Back: Escape<br />

Trucos originales del juego:

Versión J2ME/BREW:<br />
Abres menu e ingresa los siguientes numeros.<br />
3666 -> Abre el menú debug.<br />
43629 -> Da al jugador maximo de salud y armadura.<br />
4332 -> Da al jugador todas las llaves, items y armas.<br />
3366 -> Inicia el testeo de velocidad, "Benchmark".<br />

## English
Doom RPG Reverse Engineering By [GEC]<br />
Created by Erick Vásquez García.

Current version 0.2.2

You need CMake to make the project.<br />
What you need for the project is:
  * SDL2
  * SDL2-Mixer
  * Zlib
  * FluidSynth

Default key configuration:

Move Forward: Up<br />
Move Backward: Down<br />
Move Left: A<br />
Move Right: D<br />
Turn Left: Left<br />
Turn Right: Right<br />
Atk/Talk/Use: Return<br />
Next Weapon: Z<br />
Prev Weapon: X<br />
Pass Turn: C<br />
Automap: Tab<br />
Menu Open/Back: Escape<br />

Original game cheat codes:

J2ME/BREW Version:<br />
3666 -> Opens debug menu.<br />
43629 -> Gives max health and armor to the player.<br />
4332 -> Gives all keys, items and weapons to the player.<br />
3366 -> Starts speed test "Benchmark".<br />
