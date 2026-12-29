# Apple TV app

The Apple TV app is in testing and not published yet. It plays your Jellyfin library, and finds and requests titles through Tipsarr.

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
