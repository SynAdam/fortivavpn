package agent

import (
	"context"
	"encoding/json"
	"net/url"
	"slices"
	"strconv"
	"sync"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// Quota is QuotaStatus in the backend's configs answer.
type Quota struct {
	Unlimited      bool  `json:"unlimited"`
	LimitBytes     int64 `json:"limit_bytes"`
	UsedBytes      int64 `json:"used_bytes"`
	RemainingBytes int64 `json:"remaining_bytes"`
	Blocked        bool  `json:"blocked"`
	BonusBytes     int64 `json:"bonus_bytes,omitempty"`
	PromoBytes     int64 `json:"promo_bytes,omitempty"`
	// EventGiftBytes is the part of LimitBytes an event's gift adds, once
	// the router took it (GiftEvent).
	EventGiftBytes int64      `json:"event_gift_bytes,omitempty"`
	ResetsAt       *time.Time `json:"resets_at,omitempty"`
}

// OutOfData says whether the allowance is spent. The backend sends no doors
// then, as it does to a phone.
func (q Quota) OutOfData() bool {
	return q.Blocked || (!q.Unlimited && q.LimitBytes > 0 && q.RemainingBytes <= 0)
}

// Path is one door of one server (DedicatedPath in the backend).
type Path struct {
	ServerID  int    `json:"server_id"`
	InboundID int    `json:"inbound_id"`
	Door      string `json:"door"`
	Label     string `json:"label"`
	URI       string `json:"uri"`
	Preferred bool   `json:"preferred,omitempty"`
	PenaltyMs int64  `json:"penalty_ms,omitempty"`
	// Spare marks a door of a server the list of locations leaves out. The
	// router dials it in the backend's order like any other door.
	Spare flag `json:"spare,omitempty"`
	// Busy says the backend marks the door's server busy, and Drain that it
	// marks the server to be emptied. A door marked Drain is busy too
	// (busy). They decide only whether the door that last worked goes first
	// (leavesBusy), and are never saved (unmarked).
	Busy  flag `json:"busy,omitempty"`
	Drain flag `json:"drain,omitempty"`
}

// Key names the door for the memory of what worked and what failed.
func (p Path) Key() DoorKey { return DoorKey{ServerID: p.ServerID, InboundID: p.InboundID} }

// busy says whether the backend marks the door's server busy or to be
// emptied, as the app reads DedicatedPath.busy.
func (p Path) busy() bool { return bool(p.Busy || p.Drain) }

// Host is the address the door dials, for the reports' server_host.
func (p Path) Host() string {
	u, err := url.Parse(p.URI)
	if err != nil {
		return ""
	}
	return u.Hostname()
}

// Place is the name of the server the door leaves from, as the backend
// writes it after the "#" of a link ("Fortiva FI Helsinki"), or the door's
// own name for a link without one.
func (p Path) Place() string {
	if u, err := url.Parse(p.URI); err == nil && u.Fragment != "" {
		return u.Fragment
	}
	return p.Label
}

// flag is a yes or no of the backend that only a plain true turns on. A
// value of another type is a no and never fails the whole answer.
type flag bool

func (f *flag) UnmarshalJSON(data []byte) error {
	*f = string(data) == "true"
	return nil
}

// Location is a place the router can leave from: a server's id and its
// name, never a link or an address.
type Location struct {
	ServerID int    `json:"server_id"`
	Label    string `json:"label"`
}

// locations reads the backend's list of places one by one. An entry without
// an id or a name is skipped, and anything that is not a list is an empty
// one, so a bad list never costs the router its doors.
type locations []Location

func (l *locations) UnmarshalJSON(data []byte) error {
	*l = nil
	var entries []json.RawMessage
	if json.Unmarshal(data, &entries) != nil {
		return nil
	}
	for _, raw := range entries {
		var at Location
		if json.Unmarshal(raw, &at) == nil && at.ServerID > 0 && at.Label != "" {
			*l = append(*l, at)
		}
	}
	return nil
}

// word is a short text of the backend. A value of another type is an empty
// one.
type word string

func (w *word) UnmarshalJSON(data []byte) error {
	var s string
	_ = json.Unmarshal(data, &s)
	*w = word(s)
	return nil
}

// What the backend says ("pick") when its answer lacks the chosen location:
// pickRefused when the router can no longer have it, pickLater when a later
// answer may hold it. No word at all means the same as pickLater.
const (
	pickRefused = "no"
	pickLater   = "later"
)

// Configs is the part of the backend's /configs/dedicated answer the router
// uses.
type Configs struct {
	Configs []string `json:"configs"`
	Paths   []Path   `json:"paths"`
	Quota   Quota    `json:"quota"`
	// Locations are more places the person can choose, by name. Their doors
	// come once one is chosen.
	Locations locations `json:"locations,omitempty"`
	// Pick says why the chosen server is not in Paths. It is read once, when
	// the answer comes, and not saved.
	Pick word `json:"pick,omitempty"`
	// Gift is an event's gift the backend offers the router, or nil.
	Gift *GiftEvent `json:"gift_event,omitempty"`
	// held is true when the answer lacked the chosen server and its doors
	// here are those of an earlier answer (keep).
	held bool
	// FetchedAt is when the agent got this answer. Not from the backend,
	// and not saved: an answer that did not change then writes nothing to
	// the flash, and a router that restarts asks the backend at once.
	FetchedAt time.Time `json:"-"`
}

// Usable is every door that can be dialled, in the backend's order. A
// backend that sends no paths sends one config per server, as for the
// oldest app builds.
func (c *Configs) Usable() []Path {
	var out []Path
	for _, p := range c.Paths {
		if p.URI != "" && p.Door != "" {
			out = append(out, p)
		}
	}
	if len(out) > 0 {
		return out
	}
	for i, uri := range c.Configs {
		if uri != "" {
			out = append(out, Path{ServerID: -1 - i, Door: "config", URI: uri})
		}
	}
	return out
}

// withoutDoors says whether the answer has nothing to dial, as when the
// allowance is used up. So does a router that has no answer yet.
func (c *Configs) withoutDoors() bool {
	return c == nil || c.Quota.OutOfData() || len(c.Usable()) == 0
}

// Has says whether a door of the server can be dialled without asking the
// backend.
func (c *Configs) Has(server int) bool {
	return len(c.doorsOf(server)) > 0
}

// doorsOf is every door of the server that can be dialled.
func (c *Configs) doorsOf(server int) []Path {
	if c == nil || server <= 0 {
		return nil
	}
	var out []Path
	for _, p := range c.Usable() {
		if p.ServerID == server {
			out = append(out, p)
		}
	}
	return out
}

// sameDoors says whether both lists dial the same links in the same order.
func sameDoors(a, b []Path) bool {
	return slices.EqualFunc(a, b, func(x, y Path) bool { return x.URI == y.URI })
}

// keep puts the doors old holds for the server into an answer without them,
// in their old place, and says whether it did. An answer with no door of a
// server at all, as when the allowance is used up, stays as it is.
func (c *Configs) keep(old *Configs, server int) bool {
	doors := old.doorsOf(server)
	if len(doors) == 0 || c.Has(server) {
		return false
	}
	if now := c.Usable(); len(now) == 0 || now[0].ServerID <= 0 {
		return false
	}
	// The marks say which server was busy when the old answer came.
	for i := range doors {
		doors[i].Busy, doors[i].Drain = false, false
	}
	at := slices.IndexFunc(old.Paths, func(p Path) bool { return p.ServerID == server })
	c.Paths = slices.Insert(c.Paths, min(at, len(c.Paths)), doors...)
	c.held = true
	return true
}

// unmarked is c with no door marked Busy or Drain, for the flash. The marks
// say which server was busy when the answer came, so an answer read after a
// restart has none, as the app adopts a kept answer with no door busy. A
// change of the marks alone then writes nothing.
//
// It copies only the fields the file holds, those with a json name. A fetch
// saves the answer after it has put it in use, and Refresh can change
// FetchedAt of that answer at the same time.
func (c *Configs) unmarked() *Configs {
	out := &Configs{Configs: c.Configs, Paths: slices.Clone(c.Paths), Quota: c.Quota, Locations: c.Locations, Pick: c.Pick, Gift: c.Gift}
	for i := range out.Paths {
		out.Paths[i].Busy, out.Paths[i].Drain = false, false
	}
	return out
}

// inPlace is a server of the answer with doors in the place of that name,
// one that is not spare when there is one, or 0.
func (c *Configs) inPlace(place string) int {
	found := 0
	for _, p := range c.Usable() {
		if place == "" || p.ServerID <= 0 || p.Place() != place {
			continue
		}
		if !p.Spare {
			return p.ServerID
		}
		if found == 0 {
			found = p.ServerID
		}
	}
	return found
}

// nameOf is the place of a server in the answer, or "".
func (c *Configs) nameOf(server int) string {
	if c == nil || server <= 0 {
		return ""
	}
	for _, p := range c.Usable() {
		if p.ServerID == server {
			return p.Place()
		}
	}
	for _, l := range c.Locations {
		if l.ServerID == server {
			return l.Label
		}
	}
	return ""
}

// Places are the locations the person can choose: the servers of the list
// that are not spare, then the backend's other locations. The picked one and
// the one in use (each empty when there is none) are always listed, whatever
// the answer says of them. When every server is spare, all of them are
// listed. A place with two servers is listed once: as one whose doors are
// here when there is one, and among those as the picked server, then the one
// in use, then the first.
func (c *Configs) Places(picked, inUse Location) []Location {
	if c == nil {
		c = &Configs{}
	}
	var all, out []Location
	for _, p := range c.Usable() {
		// A link without a server's id cannot be chosen by it.
		if p.ServerID <= 0 {
			continue
		}
		at := Location{ServerID: p.ServerID, Label: p.Place()}
		all = append(all, at)
		if !p.Spare || p.ServerID == picked.ServerID || p.ServerID == inUse.ServerID {
			out = append(out, at)
		}
	}
	if len(out) == 0 {
		out = all
	}
	out = append(out, c.Locations...)
	for _, at := range []Location{picked, inUse} {
		listed := at.ServerID <= 0 || at.Label == ""
		for _, l := range out {
			listed = listed || l.ServerID == at.ServerID
		}
		if !listed {
			out = append(out, at)
		}
	}
	return onePerPlace(out, func(server int) int {
		rank := 0
		switch server {
		case picked.ServerID:
			rank = 2
		case inUse.ServerID:
			rank = 1
		}
		if c.Has(server) {
			rank += 3
		}
		return rank
	})
}

// onePerPlace lists each place once, as the server that ranks highest.
func onePerPlace(list []Location, rank func(server int) int) []Location {
	at := map[string]int{}
	var out []Location
	for _, l := range list {
		i, seen := at[l.Label]
		if !seen {
			at[l.Label] = len(out)
			out = append(out, l)
		} else if rank(l.ServerID) > rank(out[i].ServerID) {
			out[i] = l
		}
	}
	return out
}

// busyLeaveEvery is how long after a connect left the door that last worked
// aside for a busy server (leavesBusy) the connects dial that door first
// again, busy or not, as the app's PathMemory.busySkipEvery. So the router
// is moved off a busy server at most once a day, and one whose search ended
// on that server anyway, because the other doors did not open, keeps going
// straight to it for that day.
const busyLeaveEvery = 24 * time.Hour

// leavesBusy says whether a connect leaves the door that last worked
// (Memory.LastDoor) in its place in the backend's order rather than first,
// as the app's tap does (ConnectFlow._leavesBusy in
// lib/core/state/connect_flow.dart). All of these must hold: no location is
// chosen, the backend marks the door's server busy, paths starts on another
// server that it does not mark busy, and no connect left a door aside this
// way in the last busyLeaveEvery (Memory.BusyLeft), unless the backend marks
// the door's server to be emptied (Drain). Such a door is left on every
// connect. The door is never dropped: when no door before it opens, the
// search reaches it in its place and the router connects through it. A door
// that failed lately goes last anyway (Order), so it is not left.
func leavesBusy(paths []Path, m Memory, failed map[DoorKey]time.Time, now time.Time, forget time.Duration) bool {
	last := m.LastDoor
	if m.Picked > 0 || last == nil || len(paths) == 0 {
		return false
	}
	if at, ok := failed[*last]; ok && now.Sub(at) < forget {
		return false
	}
	at := slices.IndexFunc(paths, func(p Path) bool { return p.Key() == *last })
	if at < 0 || !paths[at].busy() {
		return false
	}
	if start := paths[0]; start.busy() || start.ServerID == last.ServerID {
		return false
	}
	return bool(paths[at].Drain) || !m.leftBusyLately(now)
}

// Order puts the doors of the server the person picked first, then the door
// that last worked, then the others in the backend's order, and the doors
// that failed lately last, in the order they failed. Once a connect had to
// go through another server than the picked one (PickMissed), the door that
// last worked goes before the picked ones, so a location that is down does
// not slow every connect. The backend orders the doors for the network the
// request came from, so its order is kept wherever memory says nothing. A
// connect that leaves the door that last worked aside (leavesBusy) passes m
// without it.
func Order(paths []Path, m Memory, failed map[DoorKey]time.Time, now time.Time, forget time.Duration) []Path {
	// before is whether the door that last worked goes ahead of the picked
	// server's doors. One of that server's own does in any case.
	last := m.LastDoor
	before := m.Picked <= 0 || m.PickMissed || last != nil && last.ServerID == m.Picked
	var worked, picked, rest, late []Path
	for _, p := range paths {
		k := p.Key()
		if at, ok := failed[k]; ok && now.Sub(at) < forget {
			late = append(late, p)
			continue
		}
		switch {
		case last != nil && k == *last:
			worked = append(worked, p)
		case m.Picked > 0 && p.ServerID == m.Picked:
			picked = append(picked, p)
		default:
			rest = append(rest, p)
		}
	}
	// Oldest failure first, so the door that failed longest ago is tried
	// before the one that just did.
	for i := 1; i < len(late); i++ {
		for j := i; j > 0 && failed[late[j].Key()].Before(failed[late[j-1].Key()]); j-- {
			late[j], late[j-1] = late[j-1], late[j]
		}
	}
	out := make([]Path, 0, len(paths))
	if before {
		out = append(append(out, worked...), picked...)
	} else {
		out = append(append(out, picked...), worked...)
	}
	return append(append(out, rest...), late...)
}

// Pinger checks one door: the milliseconds a request through it took, or
// -1 when nothing came back.
type Pinger func(ctx context.Context, link string) int64

// Search checks the doors several at a time and returns the index of the
// first open one in order, as the app's checklist does: the door a one by
// one search would land on, found sooner. It returns -1 when none is open,
// and the result of every check that finished, by index (-2 for a check
// that never ran, or that the end of the search cut short).
func Search(ctx context.Context, paths []Path, ping Pinger, parallel int, stagger time.Duration) (int, []int64) {
	if parallel < 1 {
		parallel = 1
	}
	results := make([]int64, len(paths))
	done := make([]chan struct{}, len(paths))
	for i := range results {
		results[i] = -2
		done[i] = make(chan struct{})
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()

	var mu sync.Mutex
	next := 0
	var wg sync.WaitGroup
	for w := 0; w < parallel && w < len(paths); w++ {
		wg.Add(1)
		go func(w int) {
			defer wg.Done()
			// Staggered, so a door that is open answers first rather than
			// four checks fighting over one slow uplink.
			select {
			case <-time.After(time.Duration(w) * stagger):
			case <-ctx.Done():
				return
			}
			for {
				mu.Lock()
				i := next
				next++
				mu.Unlock()
				if i >= len(paths) || ctx.Err() != nil {
					return
				}
				ms := ping(ctx, paths[i].URI)
				// A check cut short because the search ended found nothing
				// about its door, so it stays -2 and is not counted closed.
				if ms >= 0 || ctx.Err() == nil {
					mu.Lock()
					results[i] = ms
					mu.Unlock()
				}
				close(done[i])
			}
		}(w)
	}

	chosen := -1
	for i := range paths {
		select {
		case <-done[i]:
		case <-ctx.Done():
		}
		if ctx.Err() != nil {
			break
		}
		mu.Lock()
		ms := results[i]
		mu.Unlock()
		if ms >= 0 {
			chosen = i
			break
		}
	}
	cancel()
	wg.Wait()
	return chosen, results
}

// Held is the doors of the tunnel for the door at chosen in paths, in the
// order the core numbers them: that door, then up to config.MaxAlternates
// standby doors, which are the doors after it in order that a check did not
// find closed. The core's door group moves a failed connection to one of
// them by itself.
func Held(paths []Path, chosen int, results []int64) []Path {
	doors := []Path{paths[chosen]}
	for i := chosen + 1; i < len(paths) && len(doors) <= config.MaxAlternates; i++ {
		if i < len(results) && results[i] == -1 {
			continue
		}
		doors = append(doors, paths[i])
	}
	return doors
}

// Request is the connect request for the doors Held returned.
func Request(doors []Path, dns []string) config.Request {
	req := config.Request{Link: doors[0].URI, DNS: dns}
	for i, p := range doors {
		if i > 0 {
			req.Alternates = append(req.Alternates, p.URI)
		}
		req.Exits = append(req.Exits, exitOf(p))
		req.Penalties = append(req.Penalties, p.PenaltyMs)
	}
	return req
}

// preferPick keeps the core's group on the chosen location while one of its
// doors works. The group goes to the door that measures best, and a standby
// door of a server nearer by would win from the location the person chose. A
// penalty only orders the doors that work, so when those of the location
// fail, the others still carry the tunnel.
func preferPick(req *config.Request, doors []Path, m Memory) {
	for i := range doors {
		if !m.at(&doors[i]) {
			req.Penalties[i] += config.OwnFirstPenalty
		}
	}
}

// exitOf names the server a door leaves from. The core only compares them,
// to prefer a standby door on the same server.
func exitOf(p Path) string {
	if p.ServerID > 0 {
		return "s" + strconv.Itoa(p.ServerID)
	}
	return p.Host()
}
