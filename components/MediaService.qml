pragma Singleton
import QtQuick
import Quickshell.Services.Mpris

// MPRIS player selection is independent from TopBar/MediaPlayerPanel.
QtObject {
    id: root

    readonly property var player: {
        var list = Mpris.players.values
        var paused = null
        for (var i = 0; i < list.length; ++i) {
            var p = list[i]
            if (!p) continue
            if (p.isPlaying || p.playbackState === MprisPlaybackState.Playing) return p
            if (p.playbackState === MprisPlaybackState.Paused && paused === null) paused = p
        }
        return paused
    }
    readonly property bool hasPlayer: player !== null && player !== undefined
    readonly property bool playing: hasPlayer
        && (player.isPlaying === true || player.playbackState === MprisPlaybackState.Playing)
    readonly property string mediaType: root.detectMediaType(player)

    function detectMediaType(p) {
        if (!p) return "music"
        var meta = p.metadata || ({})
        var url = String(meta["xesam:url"] || "")
        var lurl = url.toLowerCase()
        var mime = String(meta["xesam:mimeType"] || meta["mpris:mimeType"]
                          || meta["xesam:contentType"] || "").toLowerCase()
        if (mime.indexOf("video/") === 0) return "video"
        if (mime.indexOf("audio/") === 0) return "music"
        var videoExt = /\.(mkv|mp4|m4v|webm|avi|mov|mpg|mpeg|m2ts|ts|flv|wmv|ogv|3gp|divx|vob)([?#].*)?$/
        var audioExt = /\.(mp3|flac|ogg|oga|opus|m4a|aac|wav|wma|alac|aiff?|mid|midi|ape|wv)([?#].*)?$/
        if (videoExt.test(lurl)) return "video"
        if (audioExt.test(lurl)) return "music"
        if (/(youtube\.com|youtu\.be|vimeo\.com|twitch\.tv|netflix\.com|hulu\.com|dailymotion\.com|rutube\.ru|kick\.com|odysee\.com|bitchute\.com)/.test(lurl))
            return "video"
        var id = (String(p.identity || "") + " " + String(p.desktopEntry || "")).toLowerCase()
        var videoApps = ["mpv", "celluloid", "haruna", "totem", "dragon", "smplayer",
                         "mplayer", "kodi", "plex", "clapper", "showtime", "parole",
                         "xine", "gst-play", "bomi", "kmplayer"]
        for (var i = 0; i < videoApps.length; ++i)
            if (id.indexOf(videoApps[i]) >= 0) return "video"
        if (id.indexOf("vlc") >= 0) return lurl.length > 0 ? "video" : "music"
        return "music"
    }

    function togglePlayback() {
        if (MediaAudioService.active && MediaAudioService.mediaAvailable && MediaAudioService.activeBus.length > 0) {
            MediaAudioService.playPause()
            return
        }
        if (!root.hasPlayer) return
        if (root.playing) {
            if (root.player.canPause) root.player.pause()
            else if (root.player.canTogglePlaying) root.player.togglePlaying()
        } else {
            if (root.player.canPlay) root.player.play()
            else if (root.player.canTogglePlaying) root.player.togglePlaying()
        }
    }
    function next() {
        if (MediaAudioService.active && MediaAudioService.mediaAvailable && MediaAudioService.activeBus.length > 0) {
            MediaAudioService.next()
            return
        }
        if (root.hasPlayer && root.player.canGoNext) root.player.next()
    }
    function previous() {
        if (MediaAudioService.active && MediaAudioService.mediaAvailable && MediaAudioService.activeBus.length > 0) {
            MediaAudioService.prev()
            return
        }
        if (root.hasPlayer && root.player.canGoPrevious) root.player.previous()
    }
}
