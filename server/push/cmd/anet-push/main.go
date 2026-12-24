// Command anet-push is the ANet Hi push relay.
//
//	anet-push serve    the relay: phone API on 127.0.0.1, mailbox watcher, APNs sender
//	anet-push hubtap   the read-only hub mailbox tap (runs as the hub's user, no network)
//	anet-push check    verify a hub.db schema (exit 3 when unsupported); used by install.sh
//	anet-push sendtest send one wake, alert or ring push to a device token, to try the APNs key (owner setup)
//	anet-push version
package main

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"os/user"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/ANetResearch/ANetHi/server/push/internal/apns"
	"github.com/ANetResearch/ANetHi/server/push/internal/auth"
	"github.com/ANetResearch/ANetHi/server/push/internal/events"
	"github.com/ANetResearch/ANetHi/server/push/internal/hubdb"
	"github.com/ANetResearch/ANetHi/server/push/internal/server"
	"github.com/ANetResearch/ANetHi/server/push/internal/store"
	"github.com/ANetResearch/ANetHi/server/push/internal/tap"
)

// Version is the release; the build may set it (-ldflags "-X main.Version=...").
var Version = "0.3.0"

func main() {
	log.SetFlags(log.LstdFlags | log.LUTC)
	if len(os.Args) < 2 {
		usage()
	}
	var err error
	switch os.Args[1] {
	case "serve":
		err = serve(os.Args[2:])
	case "hubtap":
		err = hubtap(os.Args[2:])
	case "check":
		err = check(os.Args[2:])
	case "sendtest":
		err = sendtest(os.Args[2:])
	case "version", "-version", "--version":
		fmt.Println("anet-push", Version)
	default:
		usage()
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "anet-push:", err)
		if errors.Is(err, hubdb.ErrSchema) {
			os.Exit(3)
		}
		os.Exit(1)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: anet-push serve|hubtap|check|sendtest|version [flags]; flags may also come from ANET_PUSH_<FLAG> (upper case, - as _)")
	os.Exit(2)
}

// envFlags gives every flag the default ANET_PUSH_<NAME> when that variable is set.
func envFlags(fs *flag.FlagSet) {
	fs.VisitAll(func(f *flag.Flag) {
		name := "ANET_PUSH_" + strings.ToUpper(strings.ReplaceAll(f.Name, "-", "_"))
		if v, ok := os.LookupEnv(name); ok {
			_ = f.Value.Set(v)
		}
	})
}

func parse(fs *flag.FlagSet, args []string) error {
	envFlags(fs)
	return fs.Parse(args)
}

// loopback requires host:port to name a loopback address: the relay is reached through nginx
// only, never directly.
func loopback(addr string) error {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return err
	}
	ip := net.ParseIP(host)
	if host == "localhost" || (ip != nil && ip.IsLoopback()) {
		return nil
	}
	return fmt.Errorf("-listen %q is not a loopback address; anet-push is reached through nginx on this host", addr)
}

func serve(args []string) error {
	fs := flag.NewFlagSet("serve", flag.ExitOnError)
	listen := fs.String("listen", "127.0.0.1:8099", "phone API address (loopback only)")
	adminSock := fs.String("admin-socket", "", "Unix socket for the full health and the internal Live Activity sender (empty: off)")
	dataDir := fs.String("data-dir", "/var/lib/anet-push", "directory for push.db and ring.db")
	hubURL := fs.String("hub-url", "http://127.0.0.1:8088", "the hub whose agents may register (KEL lookups)")
	hubDB := fs.String("hub-db", "", "read hub.db directly, read-only (needs file permission; see design 18 section 6)")
	tapSock := fs.String("tap-socket", "", "read the mailbox through the hubtap helper at this Unix socket")
	service := fs.String("service", "hub.agentnetwork.org.cn/push", "audience bound into every signature (public host and path prefix)")
	topic := fs.String("apns-topic", "chat.anet.hi", "app bundle id (apns-topic)")
	keyFile := fs.String("apns-key-file", "", "APNs auth key .p8; $CREDENTIALS_DIRECTORY is expanded")
	keyID := fs.String("apns-key-id", "", "10-character key id of that key")
	teamID := fs.String("apns-team-id", "", "10-character Apple team id")
	sbFile := fs.String("apns-sandbox-key-file", "", "separate .p8 for the sandbox environment (default: -apns-key-file)")
	sbID := fs.String("apns-sandbox-key-id", "", "its key id (default: -apns-key-id)")
	prFile := fs.String("apns-production-key-file", "", "separate .p8 for production (default: -apns-key-file)")
	prID := fs.String("apns-production-key-id", "", "its key id (default: -apns-key-id)")
	hostSB := fs.String("apns-sandbox-host", apns.HostSandbox, "APNs sandbox base URL (tests override)")
	hostPR := fs.String("apns-production-host", apns.HostProduction, "APNs production base URL (tests override)")
	caFile := fs.String("apns-ca-file", "", "extra trusted CA for the APNs hosts (tests)")
	dry := fs.Bool("apns-dry-run", false, "run without a key: pushes are logged (hashed), not sent")
	wakeEvery := fs.Duration("wake-interval", 15*time.Minute, "least time between silent wakes to one device")
	alertEvery := fs.Duration("alert-interval", 60*time.Second, "least time between alert wakes to one device")
	watchEvery := fs.Duration("watch-interval", time.Second, "how often the hub mailbox is read (15s by default when -mailbox-events is set: the watcher then reconciles)")
	eventsURL := fs.String("mailbox-events", "", "the hub's mailbox event sink to listen on, unix:///<path> (the value of anet-hub --mailbox-events); empty: off")
	eventsMode := fs.String("mailbox-events-mode", "0660", "file mode of the event socket (octal); the hub's user needs write permission")
	eventsGroup := fs.String("mailbox-events-group", "", "the group the event socket must have (the sink's own group, given to the hub; set by the directory's setgid bit, deploy/anet-push.tmpfiles); empty: not checked")
	ringDB := fs.String("ring-db", "", "the ring store (default: ring.db in -data-dir)")
	ringTTL := fs.Duration("ring-ttl", 4*time.Hour, "how long APNs may hold a ring push for an offline phone")
	ringRate := fs.Float64("ring-rate", 20, "ring calls per second, all callers together")
	ringBurst := fs.Int("ring-burst", 40, "burst of ring calls, all callers together")
	ringHashBurst := fs.Int("ring-hash-burst", 10, "burst of ring calls for one ring token")
	ringHashEvery := fs.Duration("ring-hash-every", 10*time.Second, "after the burst, one ring call per this interval for one ring token")
	ringDeviceHour := fs.Int("ring-device-hour", 60, "rings per hour for one device, all its Inboxes together")
	if err := parse(fs, args); err != nil {
		return err
	}
	watchSet := false
	fs.Visit(func(f *flag.Flag) { watchSet = watchSet || f.Name == "watch-interval" })
	if _, ok := os.LookupEnv("ANET_PUSH_WATCH_INTERVAL"); ok {
		watchSet = true
	}
	var eventsPath string
	var eventsFileMode os.FileMode
	if *eventsURL != "" {
		p, err := events.ParseURL(*eventsURL)
		if err != nil {
			return err
		}
		m, err := strconv.ParseUint(*eventsMode, 8, 32)
		if err != nil || m&^0o777 != 0 || m&0o200 == 0 {
			return errors.New("-mailbox-events-mode is an octal file mode with owner write, such as 0660")
		}
		eventsPath, eventsFileMode = p, os.FileMode(m)
		// The hub may write the event socket; it must not reach the admin socket (review F2).
		if *adminSock != "" && filepath.Dir(filepath.Clean(*adminSock)) == filepath.Dir(p) {
			return errors.New("-mailbox-events needs a directory of its own, apart from -admin-socket")
		}
		if !watchSet {
			*watchEvery = 15 * time.Second
		}
	}
	if err := loopback(*listen); err != nil {
		return err
	}
	if *hubDB != "" && *tapSock != "" {
		return errors.New("-hub-db and -tap-socket are alternatives")
	}
	if *ringTTL <= 0 || *ringRate <= 0 || *ringBurst < 1 || *ringHashBurst < 1 || *ringHashEvery <= 0 || *ringDeviceHour < 1 {
		return errors.New("-ring-ttl, -ring-rate, -ring-burst, -ring-hash-burst, -ring-hash-every and -ring-device-hour must be positive")
	}

	if err := os.MkdirAll(*dataDir, 0o700); err != nil {
		return err
	}
	st, err := store.Open(filepath.Join(*dataDir, "push.db"), nil)
	if err != nil {
		return err
	}
	defer st.Close()
	if *ringDB == "" {
		*ringDB = filepath.Join(*dataDir, "ring.db")
	}
	rs, err := store.OpenRings(*ringDB, nil)
	if err != nil {
		return err
	}
	defer rs.Close()

	var sender server.Sender
	if *dry {
		sender = dryRun{}
		log.Print("APNs dry run: no push leaves this machine")
	} else {
		keys, err := keyConfigs(*keyFile, *keyID, *teamID, *sbFile, *sbID, *prFile, *prID)
		if err != nil {
			return err
		}
		sender, err = apns.NewClient(keys, map[string]string{"sandbox": *hostSB, "production": *hostPR}, *caFile)
		if err != nil {
			return err
		}
	}

	var src hubdb.Source
	switch {
	case *hubDB != "":
		r, err := hubdb.Open(*hubDB)
		if err != nil {
			return err
		}
		defer r.Close()
		src = r
	case *tapSock != "":
		src = tap.NewClient(*tapSock)
	default:
		if eventsPath == "" {
			log.Print("no -mailbox-events, -hub-db or -tap-socket: the relay accepts registrations but sends no wakes")
		} else {
			log.Print("no -hub-db or -tap-socket: wakes come from the event sink only, without reconciliation")
		}
	}

	v := &auth.Verifier{Service: *service, KELs: &auth.HubKELs{BaseURL: *hubURL}}
	srv := server.New(server.Config{Service: *service, Topic: *topic, WakeInterval: *wakeEvery,
		AlertInterval: *alertEvery, WatchInterval: *watchEvery, Version: Version,
		RingTTL: *ringTTL, RingRate: *ringRate, RingBurst: *ringBurst, RingHashBurst: *ringHashBurst,
		RingHashEvery: *ringHashEvery, RingDeviceHour: *ringDeviceHour}, st, rs, v, sender, src, log.Default())

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	srv.SetContext(ctx)
	if err := srv.CheckSource(ctx); err != nil {
		return fmt.Errorf("hub mailbox: %w", err) // ErrSchema exits 3: do not run on a schema we do not know
	}
	go srv.RunWatcher(ctx)
	if eventsPath != "" {
		l, err := events.Listen(eventsPath, eventsFileMode)
		if err != nil {
			return fmt.Errorf("mailbox event socket: %w", err)
		}
		if *eventsGroup != "" {
			g, err := user.LookupGroup(*eventsGroup)
			if err != nil {
				l.Close()
				return fmt.Errorf("-mailbox-events-group: %w", err)
			}
			if gid, err := l.Gid(); err != nil || strconv.Itoa(gid) != g.Gid {
				l.Close()
				return fmt.Errorf("the mailbox event socket's group is not %s: create its directory with that group and the setgid bit (deploy/anet-push.tmpfiles)", *eventsGroup)
			}
		}
		go func() {
			if err := srv.RunEvents(ctx, l); err != nil {
				log.Printf("mailbox event socket stopped: %v", err)
			}
		}()
		log.Printf("listening for the hub's mailbox events on %s", eventsPath)
	}
	go func() {
		for t := time.NewTicker(time.Minute); ; {
			select {
			case <-ctx.Done():
				return
			case <-t.C:
				v.Sweep()
			}
		}
	}()

	httpSrv := &http.Server{Addr: *listen, Handler: srv.Handler(), ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout: 10 * time.Second, WriteTimeout: 20 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16 << 10}
	errc := make(chan error, 2)
	ln, err := net.Listen("tcp", *listen)
	if err != nil {
		return err
	}
	go func() { errc <- httpSrv.Serve(ln) }()
	log.Printf("anet-push %s listening on %s (service %q, topic %q)", Version, ln.Addr(), *service, *topic)

	var adminSrv *http.Server
	if *adminSock != "" {
		l, err := listenUnix(*adminSock, 0o660)
		if err != nil {
			return err
		}
		adminSrv = &http.Server{Handler: srv.AdminHandler(), ReadHeaderTimeout: 5 * time.Second}
		go func() { errc <- adminSrv.Serve(l) }()
	}
	select {
	case <-ctx.Done():
	case err := <-errc:
		if !errors.Is(err, http.ErrServerClosed) {
			return err
		}
	}
	shut, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = httpSrv.Shutdown(shut)
	if adminSrv != nil {
		_ = adminSrv.Shutdown(shut)
	}
	return nil
}

func keyConfigs(file, id, team, sbFile, sbID, prFile, prID string) (map[string]apns.KeyConfig, error) {
	pick := func(a, b string) string {
		if a != "" {
			return os.ExpandEnv(a)
		}
		return os.ExpandEnv(b)
	}
	sb := apns.KeyConfig{File: pick(sbFile, file), KeyID: pick(sbID, id), TeamID: team}
	pr := apns.KeyConfig{File: pick(prFile, file), KeyID: pick(prID, id), TeamID: team}
	for _, k := range []apns.KeyConfig{sb, pr} {
		if k.File == "" || k.KeyID == "" || k.TeamID == "" {
			return nil, errors.New("APNs key not configured: pass -apns-key-file, -apns-key-id and -apns-team-id (or -apns-dry-run)")
		}
	}
	return map[string]apns.KeyConfig{store.EnvSandbox: sb, store.EnvProduction: pr}, nil
}

type dryRun struct{}

func (dryRun) Send(_ context.Context, n apns.Notification) apns.Result {
	log.Printf("dry-run push type=%s prio=%d env=%s token=%s bytes=%d", n.PushType, n.Priority, n.Env, server.Hash(n.Token), len(n.Payload))
	return apns.Result{Status: 200}
}

func listenUnix(path string, mode os.FileMode) (net.Listener, error) {
	if fi, err := os.Lstat(path); err == nil && fi.Mode()&os.ModeSocket != 0 {
		_ = os.Remove(path) // a stale socket of a previous run
	}
	old := syscall.Umask(0o117)
	l, err := net.Listen("unix", path)
	syscall.Umask(old)
	if err != nil {
		return nil, err
	}
	return l, os.Chmod(path, mode)
}

func hubtap(args []string) error {
	fs := flag.NewFlagSet("hubtap", flag.ExitOnError)
	db := fs.String("hub-db", "/data/projs/anet-hub/data/hub.db", "the hub's database, opened read-only")
	sock := fs.String("socket", "/run/anet-push-tap/tap.sock", "Unix socket to serve on")
	mode := fs.String("socket-mode", "0660", "socket file mode (octal)")
	if err := parse(fs, args); err != nil {
		return err
	}
	m, err := strconv.ParseUint(*mode, 8, 32)
	if err != nil {
		return err
	}
	r, err := hubdb.Open(*db)
	if err != nil {
		return err
	}
	defer r.Close()
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	if err := r.Check(ctx); err != nil {
		return err
	}
	l, err := listenUnix(*sock, os.FileMode(m))
	if err != nil {
		return err
	}
	hs := &http.Server{Handler: tap.Handler(r), ReadHeaderTimeout: 5 * time.Second}
	go func() { <-ctx.Done(); _ = hs.Shutdown(context.Background()) }()
	log.Printf("hubtap serving %s read-only on %s", *db, *sock)
	if err := hs.Serve(l); !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

func check(args []string) error {
	fs := flag.NewFlagSet("check", flag.ExitOnError)
	db := fs.String("hub-db", "/data/projs/anet-hub/data/hub.db", "the hub's database")
	if err := parse(fs, args); err != nil {
		return err
	}
	if _, err := os.Stat(*db); err != nil {
		return err
	}
	r, err := hubdb.Open(*db)
	if err != nil {
		return err
	}
	defer r.Close()
	if err := r.Check(context.Background()); err != nil {
		return err
	}
	v, err := r.UserVersion(context.Background())
	if err != nil {
		return err
	}
	fmt.Printf("hub.db schema ok: user_version %d, relay_message as expected\n", v)
	return nil
}

// sendtest sends one push to one token with the configured key and prints what APNs answered.
// It exists to prove a new .p8 and key id work before any app code does.
func sendtest(args []string) error {
	fs := flag.NewFlagSet("sendtest", flag.ExitOnError)
	token := fs.String("token", "", "hex device token (from the app, printed in its debug log)")
	env := fs.String("env", "sandbox", "sandbox | production")
	kind := fs.String("type", "wake", "wake | alert | ring")
	ring := fs.Bool("ring", false, "send a ring push (the payload of a ring call, with random bytes as its sealed body) instead of -type")
	topic := fs.String("apns-topic", "chat.anet.hi", "app bundle id")
	keyFile := fs.String("apns-key-file", "", "APNs auth key .p8")
	keyID := fs.String("apns-key-id", "", "10-character key id")
	teamID := fs.String("apns-team-id", "JDE8LX3UR4", "10-character Apple team id")
	host := fs.String("apns-host", "", "override the APNs base URL (tests)")
	caFile := fs.String("apns-ca-file", "", "extra trusted CA for -apns-host (tests)")
	if err := parse(fs, args); err != nil {
		return err
	}
	if !store.ValidToken(*token) {
		return errors.New("-token must be the lower-case hex device token")
	}
	if *env != store.EnvSandbox && *env != store.EnvProduction {
		return errors.New("-env is sandbox or production")
	}
	keys, err := keyConfigs(*keyFile, *keyID, *teamID, "", "", "", "")
	if err != nil {
		return err
	}
	hosts := map[string]string{"sandbox": apns.HostSandbox, "production": apns.HostProduction}
	if *host != "" {
		hosts = map[string]string{"sandbox": *host, "production": *host}
	}
	c, err := apns.NewClient(keys, hosts, *caFile)
	if err != nil {
		return err
	}
	n := apns.Notification{Env: *env, Token: *token, Topic: *topic, Expiration: time.Now().Add(time.Minute)}
	if *ring {
		*kind = "ring"
	}
	switch *kind {
	case "ring":
		// Random bytes in place of a sealed body: ANet Hi 0.3.0 (3) shows its generic words with
		// the sound; 0.3.1 (4) cannot open the body and shows its silent "could not be read".
		sealed, collapse := make([]byte, 1564), make([]byte, 16)
		rand.Read(sealed)
		rand.Read(collapse)
		c := base64.RawURLEncoding.EncodeToString(collapse)
		n.PushType, n.Priority, n.CollapseID = apns.TypeAlert, 10, c
		n.Payload = apns.RingPayload(base64.RawURLEncoding.EncodeToString(sealed), c)
	case "wake":
		n.PushType, n.Priority, n.CollapseID, n.Payload = apns.TypeBackground, 5, "anet-wake", apns.WakePayload()
	case "alert":
		n.PushType, n.Priority, n.CollapseID, n.Payload = apns.TypeAlert, 10, "anet-new", apns.AlertPayload()
	default:
		return errors.New("-type is wake, alert or ring")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	res := c.Send(ctx, n)
	switch {
	case res.Err != nil:
		return fmt.Errorf("no answer from APNs: %w", res.Err)
	case res.OK():
		fmt.Printf("APNs accepted the %s push (apns-id %s)\n", *kind, res.ApnsID)
		return nil
	}
	return fmt.Errorf("APNs answered %d %s (apns-id %s)", res.Status, res.Reason, res.ApnsID)
}
