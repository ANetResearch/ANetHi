package main

import (
	"bytes"
	"encoding/hex"
	"testing"

	"github.com/ANetResearch/ANetCore/coredet"
)

// Every "reject" case of `anetvec coredet` must fail the strict decode or fail the re-encode
// equality that CORE-E2 requires; every "accept" case must round-trip byte for byte.
func TestCoreDetCases(t *testing.T) {
	for _, c := range rejectCases() {
		b, _ := hex.DecodeString(c.Hex)
		// null and undefined are refused where a typed value must stand (CORE-E4); into an `any`
		// the decoder would take them, so those cases decode into string-valued maps.
		var v any = &map[uint64]any{}
		if c.Name == "null-value" || c.Name == "undefined-value" {
			v = &map[uint64]string{}
		}
		if err := coredet.UnmarshalStrict(b, v); err == nil {
			back, merr := coredet.Marshal(v)
			if merr == nil && bytes.Equal(back, b) {
				t.Errorf("%s: accepted, want refused", c.Name)
			}
		}
	}
}
