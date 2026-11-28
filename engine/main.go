//go:build !nofuse

package main

import (
	"context"
	"encoding/json"
	"flag"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
)

func onSignal(fn func()) {
	ch := make(chan os.Signal, 1)
	signal.Notify(ch, syscall.SIGINT, syscall.SIGTERM)
	go func() {
		<-ch
		log.Printf("signal received, unmounting")
		fn()
	}()
}

func main() {
	home, _ := os.UserHomeDir()
	app := home + "/Library/Application Support/GDriveMount"
	confPath := flag.String("config", app+"/rclone.conf", "rclone.conf holding the Google credentials")
	remote := flag.String("remote", "gdrive", "remote name in the config")
	mnt := flag.String("mount", home+"/GDrive", "mount point")
	cacheDir := flag.String("cache", home+"/Library/Caches/GDriveMount/blocks", "cache directory (wiped on start)")
	cacheGB := flag.Int64("cache-max-gb", 100, "cache size limit in GB")
	aheadMB := flag.Int64("ahead-mb", 1024, "max read-ahead for a playing stream, MB")
	workers := flag.Int("workers", 8, "parallel downloads")
	statusAddr := flag.String("status", "127.0.0.1:5573", "status HTTP address (empty to disable)")
	fuseOpts := flag.String("o", "", "extra comma-separated FUSE options")
	ttl := flag.Duration("dir-ttl", 60*time.Second, "how long folder listings are trusted")
	flag.Parse()
	log.SetFlags(log.LstdFlags)

	conf, err := readRcloneConf(*confPath, *remote)
	if err != nil {
		log.Fatal(err)
	}
	d, err := newDriveFromConf(conf)
	if err != nil {
		log.Fatal(err)
	}
	// Fail fast if the drive can't be listed (bad login, no network).
	for attempt := 1; ; attempt++ {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		_, err = d.List(ctx, d.rootID)
		cancel()
		if err == nil {
			break
		}
		if isFatal(err) || attempt >= 10 {
			log.Fatalf("cannot list drive: %v", err)
		}
		log.Printf("waiting for drive (%v)", err)
		time.Sleep(3 * time.Second)
	}

	e, err := NewEngine(d, *cacheDir, *aheadMB<<20, *cacheGB<<30, *workers)
	if err != nil {
		log.Fatal(err)
	}
	t := NewTree(d, *ttl)

	if *statusAddr != "" {
		go func() {
			http.HandleFunc("/status", func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", "application/json")
				enc := json.NewEncoder(w)
				enc.SetIndent("", "  ")
				enc.Encode(e.Status())
			})
			log.Printf("status: %v", http.ListenAndServe(*statusAddr, nil))
		}()
	}

	var opts []string
	if *fuseOpts != "" {
		opts = strings.Split(*fuseOpts, ",")
	}
	os.MkdirAll(*mnt, 0o755)
	log.Printf("gdstream: mounting drive %s at %s (read-ahead %d MB, %d workers)", d.rootID, *mnt, *aheadMB, *workers)
	if !mount(e, t, *mnt, opts) {
		log.Fatal("mount failed")
	}
	log.Printf("unmounted")
}
