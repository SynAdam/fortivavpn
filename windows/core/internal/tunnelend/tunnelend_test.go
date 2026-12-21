package tunnelend

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"sync"
	"testing"
	"time"
)

// clock is a time the tests move by hand.
type clock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *clock) now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *clock) add(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.t = c.t.Add(d)
}

var start = time.Date(2026, 12, 21, 10, 0, 0, 0, time.UTC)

// at opens the store at path as a start of the service of version, with the
// system started at boot, on the clock c.
func at(path, version string, boot time.Time, c *clock) *Store {
	return open(path, version, boot, c.now, nil)
}

func ends(s *Store) []map[string]any { return s.Unfiled() }

func reasons(s *Store) []string {
	var out []string
	for _, e := range s.Unfiled() {
		out = append(out, e["reason"].(string))
	}
	return out
}

func TestAnEndIsKeptUntilTheAppFilesIt(t *testing.T) {
	path := filepath.Join(t.TempDir(), File)
	c := &clock{t: start}
	boot := start.Add(-time.Hour)
	s := at(path, "2.9.0", boot, c)

	s.Up()
	if got := ends(s); len(got) != 0 {
		t.Fatalf("a tunnel that is up is no end: %v", got)
	}
	c.add(95 * time.Second)
	s.Ended("signed_out")

	want := []map[string]any{{
		"id":       "1797847200000",
		"ended_ms": start.Add(95 * time.Second).UnixMilli(),
		"ran_s":    int64(95),
		"reason":   "signed_out",
	}}
	if got := ends(s); !reflect.DeepEqual(got, want) {
		t.Fatalf("ends: %v, want %v", got, want)
	}

	// The next start of the same service on the same boot keeps it as it is.
	again := at(path, "2.9.0", boot, c)
	if got := ends(again); !reflect.DeepEqual(got, want) {
		t.Fatalf("after a start: %v, want %v", got, want)
	}

	again.Filed([]string{"1797847200000"})
	if got := ends(again); len(got) != 0 {
		t.Fatalf("filed, still offered: %v", got)
	}
	if got := ends(at(path, "2.9.0", boot, c)); len(got) != 0 {
		t.Fatalf("filed, offered again after a start: %v", got)
	}
}

func TestAStartThatNeverCameUpOrWasReplacedHasNoEnd(t *testing.T) {
	path := filepath.Join(t.TempDir(), File)
	c := &clock{t: start}
	s := at(path, "2.9.0", start.Add(-time.Hour), c)

	s.Ended("verify")
	s.Up()
	c.add(time.Minute)
	s.Replaced()
	s.Ended("")
	if got := ends(s); len(got) != 0 {
		t.Fatalf("ends: %v, want none", got)
	}
}

func TestADisconnectAndAStopEachKeepTheirWord(t *testing.T) {
	path := filepath.Join(t.TempDir(), File)
	c := &clock{t: start}
	s := at(path, "2.9.0", start.Add(-time.Hour), c)

	s.Up()
	c.add(time.Minute)
	s.Ended("")
	c.add(time.Minute)
	s.Up()
	c.add(time.Minute)
	s.Ended(Killed)

	if got, want := reasons(s), []string{"", Killed}; !reflect.DeepEqual(got, want) {
		t.Fatalf("reasons %q, want %q", got, want)
	}
}

func TestAServiceThatDiedLeavesItsEndAtItsLastSignOfLife(t *testing.T) {
	boot := start.Add(-time.Hour)
	for _, tc := range []struct {
		name    string
		version string
		boot    time.Time
		want    string
	}{
		{"killed", "2.9.0", boot, Killed},
		{"by an update", "2.9.1", boot, Update},
		{"by a restart", "2.9.0", start.Add(time.Hour), Restart},
	} {
		t.Run(tc.name, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), File)
			c := &clock{t: start}
			s := at(path, "2.9.0", boot, c)
			s.Up()
			c.add(AliveEvery)
			s.alive()
			c.add(AliveEvery)
			s.alive()
			// Dies here, 30 seconds after its last sign of life.
			c.add(30 * time.Second)

			got := ends(at(path, tc.version, tc.boot, c))
			want := []map[string]any{{
				"id":       "1797847200000",
				"ended_ms": start.Add(2 * AliveEvery).UnixMilli(),
				"ran_s":    int64(120),
				"reason":   tc.want,
			}}
			if !reflect.DeepEqual(got, want) {
				t.Fatalf("ends: %v, want %v", got, want)
			}
		})
	}
}

func TestAStopOfTheServiceIsAnUpdateOrARestartWhenOneFollowed(t *testing.T) {
	boot := start.Add(-time.Hour)
	for _, tc := range []struct {
		name    string
		version string
		boot    time.Time
		want    string
	}{
		{"started again", "2.9.0", boot, Killed},
		{"an update", "2.9.1", boot, Update},
		{"a restart", "2.9.0", start.Add(time.Hour), Restart},
		{"both", "2.9.1", start.Add(time.Hour), Update},
	} {
		t.Run(tc.name, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), File)
			c := &clock{t: start}
			s := at(path, "2.9.0", boot, c)
			s.Up()
			c.add(time.Minute)
			s.Ended(Killed)
			if got := reasons(at(path, tc.version, tc.boot, c)); !reflect.DeepEqual(got, []string{tc.want}) {
				t.Fatalf("reason %q, want %q", got, tc.want)
			}
		})
	}
}

func TestAnEndIsSettledOnce(t *testing.T) {
	path := filepath.Join(t.TempDir(), File)
	c := &clock{t: start}
	boot := start.Add(-time.Hour)
	s := at(path, "2.9.0", boot, c)
	s.Up()
	c.add(time.Minute)
	s.Ended(Killed)
	// The service is started again on the same boot: a stop that was no
	// update and no restart.
	at(path, "2.9.0", boot, c)

	// Days later, an update and then a restart. The stop keeps its word.
	c.add(72 * time.Hour)
	at(path, "2.9.1", boot, c)
	if got := reasons(at(path, "2.9.1", c.now(), c)); !reflect.DeepEqual(got, []string{Killed}) {
		t.Fatalf("reason %q, want %q", got, Killed)
	}
}

func TestOnlyTheNewestEndsAreKept(t *testing.T) {
	path := filepath.Join(t.TempDir(), File)
	c := &clock{t: start}
	s := at(path, "2.9.0", start.Add(-time.Hour), c)
	for range Limit + 3 {
		s.Up()
		c.add(time.Minute)
		s.Ended("")
	}
	got := ends(at(path, "2.9.0", start.Add(-time.Hour), c))
	if len(got) != Limit {
		t.Fatalf("%d ends kept, want %d", len(got), Limit)
	}
	if first, want := got[0]["id"], "1797847380000"; first != want {
		t.Errorf("oldest kept %v, want %v, the fourth run", first, want)
	}
	if last, want := got[Limit-1]["ended_ms"], c.now().UnixMilli(); last != want {
		t.Errorf("newest kept ended at %v, want %v", last, want)
	}
}

func TestAFileThatCannotBeReadStartsEmpty(t *testing.T) {
	path := filepath.Join(t.TempDir(), File)
	if err := os.WriteFile(path, []byte("{not json"), 0o644); err != nil {
		t.Fatal(err)
	}
	c := &clock{t: start}
	var logged []string
	s := open(path, "2.9.0", start.Add(-time.Hour), c.now, func(format string, args ...any) {
		logged = append(logged, format)
	})
	if got := ends(s); len(got) != 0 {
		t.Fatalf("ends: %v", got)
	}
	if len(logged) != 1 {
		t.Errorf("logged %q, want one line", logged)
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var k kept
	if err := json.Unmarshal(raw, &k); err != nil {
		t.Fatalf("the file was not written again: %v", err)
	}
}

// What the file holds is a time, a length, a word and the service's
// version, nothing else.
func TestTheFileHoldsOnlyTimesLengthsAndWords(t *testing.T) {
	path := filepath.Join(t.TempDir(), File)
	c := &clock{t: start}
	s := at(path, "2.9.0", start.Add(-time.Hour), c)
	s.Up()
	c.add(time.Minute)
	s.Ended(Killed)
	s.Up()

	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	want := `{"run":{"id":1797847260000,"alive_ms":1797847260000,"core":"2.9.0"},` +
		`"ends":[{"id":1797847200000,"ended_ms":1797847260000,"ran_s":60,"reason":"killed","core":"2.9.0"}]}`
	if string(raw) != want {
		t.Fatalf("file\n%s\nwant\n%s", raw, want)
	}
	if _, err := os.Stat(path + ".tmp"); !os.IsNotExist(err) {
		t.Errorf("the temporary file was left: %v", err)
	}
}

func TestTickNotesTheRunUntilDone(t *testing.T) {
	path := filepath.Join(t.TempDir(), File)
	c := &clock{t: start}
	s := at(path, "2.9.0", start.Add(-time.Hour), c)
	done := make(chan struct{})
	finished := make(chan struct{})
	go func() {
		s.Tick(done)
		close(finished)
	}()
	close(done)
	select {
	case <-finished:
	case <-time.After(5 * time.Second):
		t.Fatal("Tick did not return when done closed")
	}
}
