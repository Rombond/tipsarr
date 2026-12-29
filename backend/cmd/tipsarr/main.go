package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/api"
	"github.com/Rombond/tipsarr/backend/internal/auth"
	"github.com/Rombond/tipsarr/backend/internal/avatars"
	"github.com/Rombond/tipsarr/backend/internal/boxoffice"
	"github.com/Rombond/tipsarr/backend/internal/clientip"
	"github.com/Rombond/tipsarr/backend/internal/clients/tvdb"
	"github.com/Rombond/tipsarr/backend/internal/config"
	"github.com/Rombond/tipsarr/backend/internal/demo"
	"github.com/Rombond/tipsarr/backend/internal/events"
	"github.com/Rombond/tipsarr/backend/internal/follow"
	"github.com/Rombond/tipsarr/backend/internal/i18n"
	"github.com/Rombond/tipsarr/backend/internal/imdb"
	"github.com/Rombond/tipsarr/backend/internal/issues"
	"github.com/Rombond/tipsarr/backend/internal/jobs"
	"github.com/Rombond/tipsarr/backend/internal/library"
	"github.com/Rombond/tipsarr/backend/internal/marks"
	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/playback"
	"github.com/Rombond/tipsarr/backend/internal/push"
	"github.com/Rombond/tipsarr/backend/internal/ratings"
	"github.com/Rombond/tipsarr/backend/internal/requests"
	"github.com/Rombond/tipsarr/backend/internal/server"
	"github.com/Rombond/tipsarr/backend/internal/stats"
	"github.com/Rombond/tipsarr/backend/internal/store"
	"github.com/Rombond/tipsarr/backend/internal/suggestions"
	"github.com/Rombond/tipsarr/backend/internal/teasers"
	"github.com/Rombond/tipsarr/backend/internal/trailers"
)

func main() {
	cfg := config.Load()
	setupLogging(cfg.LogLevel)

	if len(os.Args) > 1 && os.Args[1] == "openapi" {
		if err := printSpec(len(os.Args) > 2 && os.Args[2] == "yaml"); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	if err := run(cfg); err != nil {
		slog.Error("fatal", "err", err)
		os.Exit(1)
	}
}

func run(cfg config.Config) error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	dm := demo.FromEnv()
	if dm.Enabled {
		// a public throwaway sandbox: nothing may leave the process but calls to the demo gateway
		cfg.DryRun = true
		demo.Restrict(dm.AllowDial)
		avatars.RestrictDial(demo.DialControl(dm.AllowDial))
		slog.Warn("DEMO MODE: dry-run forced, outbound connections limited", "allowed", dm.AllowDial)
	}
	if err := dropPrivileges(cfg.ConfigDir); err != nil {
		return err
	}
	if err := os.MkdirAll(cfg.ConfigDir, 0o700); err != nil {
		return err
	}
	secretKey, err := store.LoadSecretKey(cfg.ConfigDir)
	if err != nil {
		return err
	}
	st, err := store.Open(ctx, cfg.DBURL)
	if err != nil {
		return err
	}
	defer st.Close()
	if err := st.EnableSecrets(ctx, secretKey); err != nil {
		return fmt.Errorf("secrets: %w", err)
	}
	slog.Info("database ready", "engine", st.Dialect)

	if cfg.JellyfinURL != "" {
		if cur, _ := st.GetSetting(ctx, auth.SettingJellyfinURL); cur == "" {
			if err := st.SetSetting(ctx, auth.SettingJellyfinURL, cfg.JellyfinURL); err != nil {
				return err
			}
			slog.Info("Jellyfin URL seeded from TIPSARR_JELLYFIN_URL")
		}
	}

	if dm.Enabled {
		if err := demoLocks(ctx, st, dm, cfg.JellyfinURL); err != nil {
			return err
		}
	}
	lib := library.New(st)
	jm := jobs.New(st)
	jm.Register(jobs.Job{Name: "library-sync", Every: 6 * time.Hour, InitialDelay: 10 * time.Second, Run: func(ctx context.Context) (i18n.Msg, error) {
		if !lib.Configured(ctx) {
			return i18n.M("srv.job.skip.no_jellyfin_key"), jobs.ErrSkipped
		}
		r, err := lib.SyncLibrary(ctx)
		return r.Msg(), err
	}})
	jm.Register(jobs.Job{Name: "history-sync", Every: time.Hour, InitialDelay: 40 * time.Second, Run: func(ctx context.Context) (i18n.Msg, error) {
		if !lib.Configured(ctx) {
			return i18n.M("srv.job.skip.no_jellyfin_key"), jobs.ErrSkipped
		}
		r, err := lib.SyncHistory(ctx, "")
		return r.Msg(), err
	}})
	hub := events.New()
	jm.OnChange = func(name, status string, msg i18n.Msg, text string) {
		hub.Publish("sync.status", "", map[string]any{"job": name, "state": status, "message": text, "messageCode": msg.Code, "messageParams": msg.StringParams(), "messageArgs": msg.OrderedArgs()}, true)
	}
	// TIPSARR_TMDB_URL, TIPSARR_TMDB_IMAGE_URL and TIPSARR_BOXOFFICE_URL point the server at fakes (see dev/README.md); unset = the real services.
	mediaSvc := media.New(st, os.Getenv("TIPSARR_TMDB_URL"))
	notifier := notify.New(st, cfg.DryRun)
	for _, h := range notifier.BlockedWebhooks(ctx) {
		slog.Warn("webhook points at a private or local address and will be refused: allow the host in Settings > Webhooks > Allowed internal hosts",
			"webhook", h.Name, "url", h.URL)
	}
	pusher := push.New(st, cfg.DryRun)
	if dm.Enabled {
		notifier.Offline = true // webhooks can be written and previewed, never sent; no push either
	} else {
		notifier.SetPusher(pusher)
	}
	sugg := suggestions.New(st, mediaSvc, hub)
	// Trailer files come from the optional trailer-resolver sidecar, which writes them into a shared folder that is mounted
	// read-only here (TIPSARR_TRAILERS_DIR, default <config>/trailers). The feature is off until an admin turns it on.
	trailerDir := os.Getenv("TIPSARR_TRAILERS_DIR")
	if trailerDir == "" {
		trailerDir = filepath.Join(cfg.ConfigDir, "trailers")
	}
	trailerFiles := trailers.New(st, trailerDir)
	teaserSvc := teasers.New(st, mediaSvc, sugg, trailerFiles)
	if !dm.Enabled { // heavy or outbound-only jobs: never in a demo sandbox
		jm.Register(jobs.Job{Name: "ytdlp-update", Every: 12 * time.Hour, InitialDelay: 10 * time.Minute, Run: trailerFiles.UpdateTools})
		jm.Register(jobs.Job{Name: "teaser-pool", Every: 2 * time.Hour, InitialDelay: 2 * time.Minute, Run: teaserSvc.RefreshPool})
		jm.Register(jobs.Job{Name: "trailer-files-sync", Every: time.Minute, InitialDelay: 45 * time.Second, Quiet: true, Run: trailerFiles.Sync})
	}
	lib.OnHistoryChanged = sugg.QueueRefresh
	box := boxoffice.New(st, mediaSvc, os.Getenv("TIPSARR_BOXOFFICE_URL"))
	jm.Register(jobs.Job{Name: "boxoffice-refresh", Every: 12 * time.Hour, InitialDelay: time.Minute, Run: box.Refresh})
	// IMDb ratings for shows and episodes (issue #71): the daily files of the IMDb non-commercial
	// datasets (licence: personal, non-commercial use; each server downloads them itself and keeps
	// only its own shows). TIPSARR_IMDB_RATINGS=false turns the job off; TIPSARR_IMDB_URL points it
	// at a fake (dev and demo).
	imdbSvc := imdb.New(st, mediaSvc, os.Getenv("TIPSARR_IMDB_URL"))
	if !dm.Enabled && os.Getenv("TIPSARR_IMDB_RATINGS") != "false" && os.Getenv("TIPSARR_IMDB_RATINGS") != "0" {
		jm.Register(jobs.Job{Name: "imdb-ratings", Every: 24 * time.Hour, InitialDelay: 3 * time.Minute, Run: imdbSvc.Refresh})
	}
	reqSvc := requests.New(st, mediaSvc, hub, notifier, cfg.DryRun)
	reqSvc.SetLibrary(lib)
	reqSvc.SetIMDB(imdbSvc)
	if v := os.Getenv("TIPSARR_TVDB"); !dm.Enabled && v != "false" && v != "0" {
		reqSvc.SetTVDB(tvdb.New(os.Getenv("TIPSARR_TVDB_URL")), strings.TrimSpace(os.Getenv("TIPSARR_TVDB_API_KEY")))
	}
	var followSvc *follow.Service
	if !dm.Enabled { // a demo sandbox never pushes
		followSvc = follow.New(st, pusher)
		reqSvc.SetLive(followSvc)
		followSvc.Start(ctx)
	}
	mediaSvc.SetSeasonSource(reqSvc.SeasonSource()) // TV seasons numbered like Sonarr (TVDB)
	issueSvc := issues.New(st, mediaSvc, hub, notifier)
	issueSvc.SetArr(reqSvc)
	jm.Register(jobs.Job{Name: "request-poll", Every: 15 * time.Second, InitialDelay: 20 * time.Second, Quiet: true, Run: func(ctx context.Context) (i18n.Msg, error) {
		n, err := reqSvc.Poll(ctx)
		return i18n.M("srv.job.poll.inflight", "count", n), err
	}})

	jm.Register(jobs.Job{Name: "servarr-import", Every: time.Hour, InitialDelay: 90 * time.Second, Run: reqSvc.ImportFromServarr})
	jm.Register(jobs.Job{Name: "housekeeping", Every: time.Hour, InitialDelay: 2 * time.Minute, Quiet: true, Run: func(ctx context.Context) (i18n.Msg, error) {
		if err := st.PurgeExpiredSessions(ctx); err != nil {
			return i18n.Msg{}, err
		}
		return i18n.M("srv.job.housekeeping.purged"), st.PurgeExpiredCache(ctx)
	}})
	pb := playback.New(st, mediaSvc)
	jm.Register(jobs.Job{Name: "playback-sync", Every: time.Hour, InitialDelay: 2*time.Minute + 30*time.Second, Run: func(ctx context.Context) (i18n.Msg, error) {
		msg, err := pb.Sync(ctx)
		switch {
		case errors.Is(err, playback.ErrNotInstalled):
			return i18n.M("srv.job.skip.playback_missing"), jobs.ErrSkipped
		case errors.Is(err, playback.ErrNoAPIKey):
			return i18n.M("srv.job.skip.no_jellyfin_key"), jobs.ErrSkipped
		}
		return msg, err
	}})
	jm.Start(ctx)

	// A fresh install must be claimed with a one-time token that only appears in this log, so a stranger
	// who reaches the port first cannot point Tipsarr at their own "Jellyfin". On by default unless
	// TIPSARR_JELLYFIN_URL is set; TIPSARR_SETUP_TOKEN=false turns it off.
	setupToken := ""
	if cur, _ := st.GetSetting(ctx, auth.SettingJellyfinURL); cur == "" && cfg.RequireSetupToken {
		raw := make([]byte, 12)
		if _, err := rand.Read(raw); err != nil {
			return err
		}
		setupToken = hex.EncodeToString(raw)
		slog.Warn("first run: open Tipsarr in a browser and enter this setup token", "token", setupToken)
	}

	trusted, err := clientip.Parse(cfg.TrustedProxies)
	if err != nil {
		return fmt.Errorf("TIPSARR_TRUSTED_PROXIES: %w", err)
	}
	authSvc := auth.New(st)
	authSvc.SetSessionTTL(cfg.SessionTTL)
	authSvc.SetRecheckGrace(cfg.RecheckGrace)
	handler, _ := server.New(api.Deps{
		Store: st, Stats: stats.New(st), Ratings: ratings.New(st), Auth: authSvc, ClientIP: trusted, Media: mediaSvc, Library: lib, Jobs: jm, Requests: reqSvc, Issues: issueSvc, Avatars: avatars.New(cfg.ConfigDir, st), Suggestions: sugg, Teasers: teaserSvc, Trailers: trailerFiles, BoxOffice: box, IMDB: imdbSvc, Marks: marks.New(st, mediaSvc), LoginLimiter: auth.NewLimiter(st), SetupToken: setupToken, SecureCookies: cfg.SecureCookies, Hub: hub, Notify: notifier, Push: pusher, Follow: followSvc,
		DryRun: cfg.DryRun, NoSeerrAPI: !cfg.SeerrAPI, Demo: dm.Enabled, ConfigDir: cfg.ConfigDir, ImageBaseURL: os.Getenv("TIPSARR_TMDB_IMAGE_URL"), TVDBImageURL: os.Getenv("TIPSARR_TVDB_IMAGE_URL"),
	})
	if cfg.DryRun {
		slog.Warn("DRY-RUN is ON: nothing will be sent to Radarr/Sonarr (set TIPSARR_DRY_RUN=false to disable)")
	}
	// WriteTimeout covers ordinary answers; the event stream and teaser videos clear it per request.
	srv := &http.Server{Addr: cfg.Addr, Handler: handler, ReadHeaderTimeout: 10 * time.Second, ReadTimeout: time.Minute,
		WriteTimeout: 2 * time.Minute, IdleTimeout: 2 * time.Minute}

	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		_ = srv.Shutdown(shutdown)
	}()

	slog.Info("listening", "addr", cfg.Addr, "version", api.Version)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

// printSpec writes the OpenAPI spec to stdout without opening a DB.
// printSpec writes the OpenAPI spec: JSON 3.1 for the web client, or (yaml) the OpenAPI 3.0.3 YAML
// that the mobile client generators read, which every generator supports.
func printSpec(yaml bool) error {
	_, a := server.New(api.Deps{})
	var b []byte
	var err error
	if yaml {
		b, err = a.OpenAPI().DowngradeYAML()
	} else {
		b, err = a.OpenAPI().MarshalJSON()
	}
	if err != nil {
		return err
	}
	_, err = os.Stdout.Write(append(b, '\n'))
	return err
}

func setupLogging(level string) {
	var l slog.Level
	_ = l.UnmarshalText([]byte(level))
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stderr, &slog.HandlerOptions{Level: l})))
}

// demoLocks pins the settings a demo visitor may not change: the TMDB key (the gateway's proxy holds the real one),
// the Jellyfin key and the public address.
func demoLocks(ctx context.Context, st *store.Store, dm demo.Config, jellyfinURL string) error {
	locked := map[string]string{auth.SettingTMDBKey: "via-demo-gateway", auth.SettingJellyfinAPIKey: demo.JellyfinAPIKey, notify.SettingPublicURL: dm.PublicURL}
	if jellyfinURL != "" {
		locked[auth.SettingJellyfinURL] = jellyfinURL
	}
	for k, v := range locked {
		if err := st.SetSetting(ctx, k, v); err != nil {
			return err
		}
	}
	return nil
}
