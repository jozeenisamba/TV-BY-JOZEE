# TV-BY-JOZEE
TV BY JOZEE Android App

## Stream playback

The app uses `media_kit` with native video libraries for playback. It supports
additional stream protocols and formats, including HLS, RTMP, and RTSP. A
channel may still fail if its source is offline, restricted, or uses a codec
that the device cannot decode.

## Remote app content

The app checks GitHub Pages for the latest HTML and channel playlist whenever
it starts. If the remote files cannot be reached, it uses the copies bundled
with the app.

GitHub Pages must use **GitHub Actions** as its deployment source. The publish
workflow attempts to enable Pages automatically; if GitHub denies that request,
enable it under **Settings → Pages**.

To publish changes without rebuilding the APK, edit `tv-by-jozee.html` for the
app layout/categories, `assets/channels_streams.m3u` for channels, or
`assets/images/tv_by_jozee_ultimate.png` for the Home cover, then push the
changes to `main`. The **Publish remote app content** workflow deploys the
files; users receive them the next time they open the app.

The Android launcher icon is generated from a square crop of the same artwork.
Changing the Home cover can be published online; changing the launcher icon
requires building and distributing a new APK.
