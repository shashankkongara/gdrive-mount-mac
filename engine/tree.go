package main

import (
	"context"
	"log"
	"strings"
	"sync"
	"time"
)

// Tree caches folder listings and resolves paths to Nodes.
// Stale listings are served immediately and refreshed in the background.
type Tree struct {
	d    *Drive
	root *Node
	ttl  time.Duration

	mu    sync.Mutex
	dirs  map[string]*dirEntry
	calls map[string]*dirCall
}

type dirEntry struct {
	kids       []*Node
	byName     map[string]*Node
	fetched    time.Time
	refreshing bool
}

type dirCall struct {
	done chan struct{}
	de   *dirEntry
	err  error
}

// A virtual empty file at the volume root asks Spotlight not to index it.
var neverIndex = &Node{ID: "virtual:never_index", Name: ".metadata_never_index", MTime: time.Unix(0, 0)}

func NewTree(d *Drive, ttl time.Duration) *Tree {
	return &Tree{
		d:     d,
		root:  &Node{ID: d.rootID, Name: "/", IsDir: true, MTime: time.Now()},
		ttl:   ttl,
		dirs:  map[string]*dirEntry{},
		calls: map[string]*dirCall{},
	}
}

func (t *Tree) fetch(id string) (*dirEntry, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	kids, err := t.d.List(ctx, id)
	if err != nil {
		return nil, err
	}
	if id == t.root.ID {
		kids = append(kids, neverIndex)
	}
	de := &dirEntry{kids: kids, byName: make(map[string]*Node, len(kids)), fetched: time.Now()}
	for _, k := range kids {
		de.byName[k.Name] = k
	}
	return de, nil
}

func (t *Tree) dir(id string) (*dirEntry, error) {
	t.mu.Lock()
	if de := t.dirs[id]; de != nil {
		if time.Since(de.fetched) > t.ttl && !de.refreshing {
			de.refreshing = true
			go t.refresh(id)
		}
		t.mu.Unlock()
		return de, nil
	}
	if c := t.calls[id]; c != nil {
		t.mu.Unlock()
		<-c.done
		return c.de, c.err
	}
	c := &dirCall{done: make(chan struct{})}
	t.calls[id] = c
	t.mu.Unlock()

	c.de, c.err = t.fetch(id)
	t.mu.Lock()
	delete(t.calls, id)
	if c.err == nil {
		t.dirs[id] = c.de
	}
	t.mu.Unlock()
	close(c.done)
	return c.de, c.err
}

func (t *Tree) refresh(id string) {
	de, err := t.fetch(id)
	t.mu.Lock()
	defer t.mu.Unlock()
	if err != nil {
		log.Printf("refresh listing %s: %v", id, err)
		if old := t.dirs[id]; old != nil {
			old.refreshing = false
		}
		return
	}
	t.dirs[id] = de
}

// Lookup resolves a slash-separated path.
func (t *Tree) Lookup(path string) (*Node, error) {
	path = strings.Trim(path, "/")
	if path == "" {
		return t.root, nil
	}
	cur := t.root
	for _, part := range strings.Split(path, "/") {
		if !cur.IsDir {
			return nil, errNotFound
		}
		de, err := t.dir(cur.ID)
		if err != nil {
			return nil, err
		}
		n := de.byName[part]
		if n == nil {
			return nil, errNotFound
		}
		cur = n
	}
	return cur, nil
}

// Children lists a folder by path.
func (t *Tree) Children(path string) ([]*Node, error) {
	n, err := t.Lookup(path)
	if err != nil {
		return nil, err
	}
	if !n.IsDir {
		return nil, errNotFound
	}
	de, err := t.dir(n.ID)
	if err != nil {
		return nil, err
	}
	return de.kids, nil
}
