// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

// Package geopack keeps every country's addresses packed, for the setting
// "a country's sites without the VPN" (config/direct.go) on a device with
// little flash, and unpacks the one country picked.
//
// The router ships geoip.dat with the private addresses and the countries
// most people pick, and every country's IPv4 addresses in CountriesFile,
// packed with gzip: about 1.9 MB instead of 5.6 MB (cmd/geotrim writes
// both). Unpack writes a geoip.dat to memory with geoip.dat's lists and the
// picked country's, and nothing more, so the core reads one country's list
// as it does for a country geoip.dat holds.
package geopack

import (
	"bufio"
	"compress/gzip"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"google.golang.org/protobuf/encoding/protowire"
	"google.golang.org/protobuf/proto"

	"github.com/xtls/xray-core/common/geodata"
)

// CountriesFile is the packed file of every country's addresses, next to
// geoip.dat.
const CountriesFile = "countries.dat.gz"

// maxEntry is the most one country's list may take: the United States, the
// largest, takes about 1 MB. A larger length means the file is damaged.
const maxEntry = 32 << 20

// Write packs list into path, with no name or time in the header, so the
// same lists give the same bytes.
func Write(path string, list *geodata.GeoIPList) error {
	data, err := proto.Marshal(list)
	if err != nil {
		return err
	}
	f, err := os.Create(path)
	if err != nil {
		return err
	}
	return writeGzip(f, data)
}

// writeGzip packs data into f, and closes f.
func writeGzip(f *os.File, data []byte) error {
	zw, err := gzip.NewWriterLevel(f, gzip.BestCompression)
	if err == nil {
		_, err = zw.Write(data)
		if cerr := zw.Close(); err == nil {
			err = cerr
		}
	}
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	return err
}

// Unpack makes the routing data hold the addresses of country, and returns
// the directory the core is to read it from (XRAY_LOCATION_ASSET).
//
// dir holds geoip.dat and geosite.dat, and may hold CountriesFile. When
// country is "" or geoip.dat holds its list, that is dir, and out is
// removed, so no country picked before stays in memory. Otherwise Unpack
// writes out/geoip.dat with geoip.dat's lists and the country's from
// CountriesFile, copies geosite.dat beside it, and returns out. It reads
// CountriesFile as a stream and holds only the country's list. On an
// error it returns dir, which lacks the country's list.
func Unpack(dir, country, out string) (string, error) {
	country = strings.TrimSpace(country)
	held, err := os.ReadFile(filepath.Join(dir, "geoip.dat"))
	if err != nil {
		return dir, err
	}
	if country == "" || holds(held, country) {
		_ = os.RemoveAll(out)
		return dir, nil
	}
	entry, err := find(filepath.Join(dir, CountriesFile), country)
	if err != nil {
		return dir, err
	}
	sites, err := os.ReadFile(filepath.Join(dir, "geosite.dat"))
	if err != nil {
		return dir, err
	}
	if err := os.MkdirAll(out, 0o755); err != nil {
		return dir, err
	}
	// A list is its entries one after another, so geoip.dat's bytes with
	// one more entry are a list that holds the country too.
	ips := protowire.AppendBytes(protowire.AppendTag(held, 1, protowire.BytesType), entry)
	if err := replace(filepath.Join(out, "geoip.dat"), ips); err != nil {
		return dir, err
	}
	if err := replace(filepath.Join(out, "geosite.dat"), sites); err != nil {
		return dir, err
	}
	return out, nil
}

// holds reports whether list, a GeoIPList, has an entry for code.
func holds(list []byte, code string) bool {
	for len(list) > 0 {
		num, typ, n := protowire.ConsumeTag(list)
		if n < 0 {
			return false
		}
		list = list[n:]
		if num == 1 && typ == protowire.BytesType {
			v, m := protowire.ConsumeBytes(list)
			if m < 0 {
				return false
			}
			if strings.EqualFold(entryCode(v), code) {
				return true
			}
			list = list[m:]
			continue
		}
		m := protowire.ConsumeFieldValue(num, typ, list)
		if m < 0 {
			return false
		}
		list = list[m:]
	}
	return false
}

// entryCode is the code of entry, a GeoIP, or "" when entry is cut short
// before it.
func entryCode(entry []byte) string {
	for len(entry) > 0 {
		num, typ, n := protowire.ConsumeTag(entry)
		if n < 0 {
			return ""
		}
		entry = entry[n:]
		if num == 1 && typ == protowire.BytesType {
			v, m := protowire.ConsumeBytes(entry)
			if m < 0 {
				return ""
			}
			return string(v)
		}
		m := protowire.ConsumeFieldValue(num, typ, entry)
		if m < 0 {
			return ""
		}
		entry = entry[m:]
	}
	return ""
}

// find reads the packed list at path up to the entry for code and returns
// that entry. It skips the others by their code alone, which comes first
// in each, so it never holds more than the one it returns.
func find(path, code string) ([]byte, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	zr, err := gzip.NewReader(f)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", CountriesFile, err)
	}
	defer zr.Close()
	br := bufio.NewReaderSize(zr, 64<<10)
	for {
		tag, err := binary.ReadUvarint(br)
		if errors.Is(err, io.EOF) {
			return nil, fmt.Errorf("%s holds no list for %q", CountriesFile, code)
		}
		if err != nil {
			return nil, fmt.Errorf("%s: %w", CountriesFile, err)
		}
		if num, typ := protowire.DecodeTag(tag); num != 1 || typ != protowire.BytesType {
			return nil, fmt.Errorf("%s is not a list of addresses", CountriesFile)
		}
		size, err := binary.ReadUvarint(br)
		if err != nil || size > maxEntry {
			return nil, fmt.Errorf("%s is damaged", CountriesFile)
		}
		head, _ := br.Peek(min(int(size), 64))
		if c := entryCode(head); c != "" && !strings.EqualFold(c, code) {
			if _, err := br.Discard(int(size)); err != nil {
				return nil, fmt.Errorf("%s: %w", CountriesFile, err)
			}
			continue
		}
		entry := make([]byte, size)
		if _, err := io.ReadFull(br, entry); err != nil {
			return nil, fmt.Errorf("%s: %w", CountriesFile, err)
		}
		if strings.EqualFold(entryCode(entry), code) {
			return entry, nil
		}
	}
}

// replace writes data to path through a new file, so the core never reads
// one half written.
func replace(path string, data []byte) error {
	tmp := path + ".new"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return os.Rename(tmp, path)
}
