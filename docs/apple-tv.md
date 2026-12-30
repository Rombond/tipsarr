# Apple TV app

The Apple TV app is in testing and not published yet. It plays your Jellyfin library, and finds and requests titles through Tipsarr.

## Sign in

Enter the address of your Tipsarr server, then your Jellyfin user name and password. Or use your phone: scan the QR code, or open Quick Connect in Jellyfin and enter the code shown on the TV. One approval is enough for Tipsarr and Jellyfin. The code shows when:

- Quick Connect is on in Jellyfin (Dashboard, General).
- The Tipsarr server has the Seerr-compatible API (see [Media players](media-players.md)).
- The TV knows Jellyfin's address: Jellyfin's public URL is set in Tipsarr, or someone already signed in on this server.

## Profiles

Several people can sign in on one Apple TV. Settings, Switch profile shows them, with a button to add someone. Hold a profile to remove it.

- With several users in the Apple TV's own settings, each one finds their own profile again when the app opens.
- With a single Apple TV user, the app asks who is watching when it opens, as soon as two people are signed in.

## Home screen

Settings, Home sets which rows show and in which order. Every Jellyfin library has its own row of recently added titles, hidden at first like favorites, sagas and trending titles.

## On the Apple TV home screen

Put Tipsarr in the top row of the Apple TV home screen: when it is selected, the titles to resume and the next episodes show above the apps, with recently added titles when there are few of them. The center button opens the title, the play button plays it. They are those of the last profile used.

## Several Apple TVs

iCloud shares the list of profiles, the Home screen and the sort order of the libraries between the Apple TVs that use the same Apple account. Passwords and sessions are never shared: a profile from another Apple TV shows as "Sign in", and needs one sign-in on each. Sound and subtitle settings stay on each Apple TV.

This happens by itself, sometimes with a delay. Settings, iCloud shows what was sent last and by which Apple TV, and has buttons to send this Apple TV's settings or to get those from iCloud.

## Skip intro and credits

A button skips the intro, the recap or the credits: press the center of the remote. Jellyfin has to know where they are, which needs a plugin such as Intro Skipper; chapters named Opening, Ending and so on work too. Swipe down during playback: the Info tab lists the parts that were found. At the end of an episode, the button plays the next one.

## What you have watched

A thin yellow band in the corner of a title means it was not watched. Once started, the band is wider and shows how far you are: in the movie or episode, or in the whole show. A watched title has no band.

## Picture quality

During playback, the Video tab sets the quality. Original plays the file as it is, and shows its definition, codec and bitrate. The other choices are bitrates below that of the file: Jellyfin converts the video, and picks the definition that suits the bitrate. They help on a slow connection. Once the converted video plays, the quality in use says in which definition it is received.

The Data tab compares the file with what reaches the Apple TV: resolution, codec, bitrate, frames per second, dynamic range and sound. The bitrate of the file is an average of everything it holds, all sound tracks included. The received one is that of the last seconds played, or the one Jellyfin announces when it converts the video.

## Several versions of a movie or episode

When Jellyfin has several files, a button next to Play shows the version and opens the list, with the format, bitrate, size, codecs and full name of each file. The best one is used first (definition, then HDR, then bitrate); a choice is kept for that title on this Apple TV. It works whether Jellyfin shows the files as one title, or a movie is in two libraries (one for 4K, for example). During playback, files of one title can also be changed in the Video tab.

The average bitrate of the file is also shown on the title page, in the file details, and in the Info and Video tabs of the player.

## Moving through a video

Pause, then swipe left or right: a small picture above the timeline shows where you are. It is read from the video itself, so nothing has to be prepared in Jellyfin.

## Watchlist

The bookmark button of a title adds it to your watchlist, the same one as on the web and in the phone apps. The Home screen shows it as a row, also for titles that are not in the library yet. Hold a poster to remove it.

## Trailers

The Trailer button plays the trailer stored next to the movie in Jellyfin. Without one, it opens the YouTube app, which must be installed on the Apple TV: tvOS has no browser, and Tipsarr only knows the YouTube link of a trailer.

To play a trailer inside the app, put the file in the movie's folder, named like the movie file followed by `-trailer`, then scan the library in Jellyfin:

```
Movies/
  Venom The Last Dance (2024)/
    Venom The Last Dance (2024).mkv
    Venom The Last Dance (2024)-trailer.mkv
```

Some players find a trailer for almost every movie because they have a trailer catalogue of their own. Tipsarr has none, and does not extract videos from YouTube.
