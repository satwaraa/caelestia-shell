pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import Quickshell
import Caelestia.Config
import Caelestia.Services
import qs.components
import qs.components.effects
import qs.services

Item {
    id: root

    required property ShellScreen screen

    // Trigger lyrics loading independently of the dashboard media tab. A plain
    // property binding with side effects is unreliable (may never re-evaluate),
    // so drive it imperatively from explicit signals instead.
    function refreshTrack(): void {
        if (!shouldBeActive)
            return;
        const p = Players.active;
        if (p)
            Lyrics.setTrack(p.trackArtist, p.trackTitle, p.trackAlbum, p.length);
        else
            Lyrics.clearTrack();
    }

    Component.onCompleted: refreshTrack()
    onShouldBeActiveChanged: refreshTrack()

    // Single driver for both concerns, running whenever a track is playing:
    //  1. refreshTrack() keeps lyrics loaded for the current song. setTrack() is
    //     idempotent (early-returns when the track is unchanged), so polling it
    //     is cheap and — unlike per-signal Connections — never misses a change.
    //  2. positionChanged() pulses MprisPlayer.position, which otherwise never
    //     advances on its own, so the current line tracks the song in real time.
    Timer {
        running: root.shouldBeActive && (Players.active?.isPlaying ?? false)
        interval: 500
        triggeredOnStart: true
        repeat: true
        onTriggered: {
            root.refreshTrack();
            Players.active?.positionChanged();
        }
    }

    Connections {
        target: Players
        function onActiveChanged(): void {
            root.refreshTrack();
        }
    }

    // Reuse the existing visualiser toggle so lyrics follow the same "desktop widgets" gate.
    readonly property bool shouldBeActive: Config.background.visualiser.enabled
    readonly property bool hasContent: Lyrics.lyrics.length > 0 && Players.active !== null
    readonly property int currentIndex: Lyrics.indexForTime(Players.active?.position ?? 0)

    // Geometry of the lyric band, centred on screen so the active line sits
    // exactly in the middle.
    readonly property real barOffset: (ShellState.componentsFor(screen)?.bar?.exclusiveZone ?? 0)
    readonly property real bandWidth: Math.min(width * 0.6, 1100)
    readonly property real bandHeight: Math.min(height * 0.34, 420)
    readonly property real bandCenterY: height * 0.5

    // Fonts — GoogleSansFlex, heavier & rounder than the defaults for a display feel.
    readonly property font currentFont: Tokens.font.headline.builders.large.size(40).vaxis("wght", 800).build()
    readonly property font otherFont: Tokens.font.headline.builders.small.size(23).vaxis("wght", 500).build()

    opacity: shouldBeActive && hasContent ? 1 : 0
    visible: opacity > 0
    anchors.fill: parent

    Behavior on opacity {
        Anim {
            type: Anim.SlowEffects
        }
    }

    // ---- Blurred + darkened wallpaper backdrop -----------------------------
    // Our own copy of the wallpaper, cropped identically to the real one, then
    // blurred and dimmed so the lyrics stay legible over any wallpaper.
    Image {
        id: wpImage

        anchors.fill: parent
        source: Wallpapers.current ? Qt.resolvedUrl(Wallpapers.current) : ""
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        visible: false
    }

    Loader {
        anchors.fill: parent
        asynchronous: true
        active: root.opacity > 0 && wpImage.status === Image.Ready

        sourceComponent: MultiEffect {
            source: wpImage
            maskSource: backdropMask
            maskEnabled: true
            blurEnabled: true
            blur: 1
            blurMax: 10
            brightness: -0.10
            saturation: -0.1
            autoPaddingEnabled: false
        }
    }

    // Alpha mask: a single smooth triangle falloff — fully transparent at the
    // top/bottom screen edges, darkest at the lyric centre. No intermediate
    // slope changes, so there are no visible band edges, just a soft vignette.
    Item {
        id: backdropMask

        anchors.fill: parent
        layer.enabled: true
        visible: false

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop {
                    position: 0.0
                    color: "transparent"
                }
                GradientStop {
                    position: root.bandCenterY / root.height
                    color: "black"
                }
                GradientStop {
                    position: 1.0
                    color: "transparent"
                }
            }
        }
    }

    // ---- Lyrics list -------------------------------------------------------
    Item {
        id: band

        width: root.bandWidth + root.barOffset
        height: root.bandHeight
        x: (root.width - width) / 2 + root.barOffset / 2
        y: root.bandCenterY - height / 2

        // Fade the top/bottom of the list so lines melt in and out.
        layer.enabled: true
        layer.effect: Mask {
            maskSource: fadeMask

            Rectangle {
                id: fadeMask

                layer.enabled: true
                visible: false
                implicitWidth: band.width
                implicitHeight: band.height
                gradient: Gradient {
                    orientation: Gradient.Vertical
                    GradientStop {
                        position: 0
                        color: "transparent"
                    }
                    GradientStop {
                        position: 0.32
                        color: "black"
                    }
                    GradientStop {
                        position: 0.68
                        color: "black"
                    }
                    GradientStop {
                        position: 1
                        color: "transparent"
                    }
                }
            }
        }

        ListView {
            id: view

            anchors.fill: parent
            interactive: false
            clip: true

            model: Lyrics.lyrics
            spacing: Tokens.spacing.large

            // Pin the current line to the exact vertical centre (begin == end),
            // so it never drifts within a range as earlier lyrics scroll past.
            highlightRangeMode: ListView.StrictlyEnforceRange
            highlightMoveDuration: Tokens.anim.durations.large
            highlightMoveVelocity: -1
            preferredHighlightBegin: (height - (currentItem?.implicitHeight ?? 0)) / 2
            preferredHighlightEnd: preferredHighlightBegin

            Component.onCompleted: {
                currentIndex = Qt.binding(() => {
                    model; // re-evaluate when lyrics change
                    return root.currentIndex;
                });
                positionViewAtIndex(currentIndex, ListView.Center);
            }
            onModelChanged: Qt.callLater(() => positionViewAtIndex(currentIndex, ListView.Center))

            delegate: Item {
                id: line

                required property string modelData
                required property int index
                readonly property bool current: ListView.isCurrentItem

                width: view.width
                implicitHeight: label.implicitHeight

                StyledText {
                    id: label

                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(implicitWidth, parent.width)
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere

                    text: line.modelData || "♪"
                    font: line.current ? root.currentFont : root.otherFont
                    color: line.current ? "white" : Qt.alpha("white", 1)

                    scale: line.current ? 1 : 0.82

                    Behavior on scale {
                        Anim {
                            type: Anim.SlowEffects
                        }
                    }
                    Behavior on color {
                        CAnim {}
                    }

                    // Strong shadow so lyrics stay legible over any wallpaper,
                    // even with a light backdrop.
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        shadowEnabled: true
                        shadowColor: "black"
                        shadowOpacity: 1
                        shadowBlur: line.current ? 1.2 : 0.9
                        shadowVerticalOffset: 2
                        blurMax: 40
                    }
                }
            }
        }
    }
}
