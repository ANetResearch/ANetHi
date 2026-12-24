package apns

import (
	"encoding/json"
	"errors"
	"time"
)

// Localisation keys of the generic alert. The app and its notification service extension ship
// both in Localizable.strings (en, zh-Hans); the relay never sends text.
const (
	AlertTitleKey = "ANET_PUSH_TITLE" // "New activity"
	AlertBodyKey  = "ANET_PUSH_BODY"  // "Open ANet Hi to see it."
)

// WakePayload is the whole payload of a background wake: no content, no counter, no sender.
func WakePayload() []byte { return []byte(`{"aps":{"content-available":1}}`) }

// AlertPayload is the alert-wake payload: generic localised text and mutable-content, so that
// the notification service extension runs, fetches and decrypts, and replaces the text.
func AlertPayload() []byte { return alertPayload(false) }

// AlertWakePayload is the alert payload plus content-available: for a device registered for
// both topics. The extension words the banner AND the app gets its background wake, so turning
// on visible notifications does not cost the phone its wakes (design 18 section 10.2). Still no
// content, counter, sender or AID.
func AlertWakePayload() []byte { return alertPayload(true) }

func alertPayload(wake bool) []byte {
	aps := map[string]any{
		"alert":           map[string]string{"title-loc-key": AlertTitleKey, "loc-key": AlertBodyKey},
		"mutable-content": 1,
		"thread-id":       "anet",
	}
	if wake {
		aps["content-available"] = 1
	}
	b, _ := json.Marshal(map[string]any{"aps": aps})
	return b
}

// RingPayload is the payload of a ring push (the feature ring of ANet Inbox 0.4.1): the sealed
// ring body and its collapse value as the Inbox sent them, under "anet", and the same alert for
// every ring: the generic localisation keys, the default sound, time-sensitive, mutable-content
// (the notification service extension opens the body on the phone and words the banner),
// content-available and the thread. Nothing in it tells the kind of the ring, the AID, the
// device token or the ring token. The collapse value repeats the apns-collapse-id header so that
// the extension can check that the body was sealed for it.
func RingPayload(sealed, collapse string) []byte {
	b, _ := json.Marshal(map[string]any{
		"anet": map[string]any{"c": collapse, "s": sealed, "v": 1},
		"aps": map[string]any{
			"alert":              map[string]string{"title-loc-key": AlertTitleKey, "loc-key": AlertBodyKey},
			"content-available":  1,
			"interruption-level": "time-sensitive",
			"mutable-content":    1,
			"sound":              "default",
			"thread-id":          "anet",
		},
	})
	return b
}

// LiveActivity is one ActivityKit push.
type LiveActivity struct {
	Event        string          // "update" | "end" | "start"
	ContentState json.RawMessage // must match the app's ContentState; JSON object
	StaleIn      time.Duration   // 0 = none
	DismissIn    time.Duration   // "end" only; 0 = system default
	Relevance    *float64
	// Alert, when set, lights up the device (required for "start").
	AlertTitle, AlertBody string
	// "start" only.
	AttributesType string
	Attributes     json.RawMessage
	InputPushToken bool // start: ask for an update token for the new activity
}

// LiveActivityPayload builds the aps dictionary. now is the timestamp ActivityKit uses to drop
// reordered pushes.
func LiveActivityPayload(la LiveActivity, now time.Time) ([]byte, error) {
	aps := map[string]any{"timestamp": now.Unix(), "event": la.Event}
	switch la.Event {
	case "update", "end", "start":
	default:
		return nil, errors.New("apns: live activity event must be update, end or start")
	}
	if len(la.ContentState) == 0 {
		return nil, errors.New("apns: live activity content-state is required")
	}
	var probe map[string]json.RawMessage
	if err := json.Unmarshal(la.ContentState, &probe); err != nil {
		return nil, errors.New("apns: content-state must be a JSON object")
	}
	aps["content-state"] = la.ContentState
	if la.StaleIn > 0 {
		aps["stale-date"] = now.Add(la.StaleIn).Unix()
	}
	if la.DismissIn > 0 && la.Event == "end" {
		aps["dismissal-date"] = now.Add(la.DismissIn).Unix()
	}
	if la.Relevance != nil {
		aps["relevance-score"] = *la.Relevance
	}
	if la.AlertTitle != "" || la.AlertBody != "" {
		aps["alert"] = map[string]string{"title": la.AlertTitle, "body": la.AlertBody}
	}
	if la.Event == "start" {
		if la.AttributesType == "" || len(la.Attributes) == 0 || la.AlertTitle == "" {
			return nil, errors.New("apns: start needs attributes-type, attributes and an alert")
		}
		aps["attributes-type"] = la.AttributesType
		aps["attributes"] = la.Attributes
		if la.InputPushToken {
			aps["input-push-token"] = 1
		}
	}
	b, err := json.Marshal(map[string]any{"aps": aps})
	if err != nil {
		return nil, err
	}
	if len(b) > 4096 {
		return nil, errors.New("apns: payload over 4096 bytes")
	}
	return b, nil
}
