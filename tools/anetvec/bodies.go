package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"

	"github.com/fxamacker/cbor/v2"

	"github.com/ANetResearch/ANetCore/anetcid"
	"github.com/ANetResearch/ANetCore/coredet"
	"github.com/ANetResearch/ANetCore/delegation"
	"github.com/ANetResearch/ANetCore/evidence"
	"github.com/ANetResearch/ANetCore/identity"
	"github.com/ANetResearch/ANetCore/tsir"
)

const goldenMetadata = `{"a2a.serviceParameters":{"A2A-Version":"1.0"}}`

type absentT struct{}

var absentKey = absentT{}

func edit(b []byte, k uint64, v any) []byte {
	var m map[uint64]cbor.RawMessage
	must(0, coredet.Unmarshal(b, &m))
	if v == absentKey {
		delete(m, k)
	} else {
		m[k] = must(coredet.Marshal(v))
	}
	return must(coredet.Marshal(m))
}

type neg struct {
	Name      string `json:"name"`
	Hex       string `json:"hex"`
	GoRefused bool   `json:"go_refused"`
}

func negs(cases []neg, decode func([]byte) error) []neg {
	for i := range cases {
		cases[i].GoRefused = decode(unhex(cases[i].Hex)) != nil
	}
	return cases
}
func n(name string, b []byte) neg { return neg{Name: name, Hex: hx(b)} }

func goldenAtts() []delegation.Attachment {
	return []delegation.Attachment{{Name: "a.txt", Mime: "text/plain", Size: 3,
		CID: "bafkreif2pall7dybz7vecqka3zo24irdwabwdi4wc55jznaq75q7eaavvu", Data: []byte("abc")}}
}

func tdSeed(role string) []byte {
	s := sha256.Sum256([]byte("anet-golden/v016/TASKDOC-3/" + role))
	return s[:]
}

func taskdoc3(fileCID string) (*tsir.TaskDoc, *delegation.TaskBinding) {
	rc := must(evidence.RequesterCommit(identity.SuiteController().AID(), tdSeed("rsalt")))
	b := &delegation.TaskBinding{
		Nonce:           base64.RawURLEncoding.EncodeToString(tdSeed("nonce")[:16]),
		RequesterCommit: rc,
		ReviewKey:       ed25519.NewKeyFromSeed(tdSeed("review-key")).Public().(ed25519.PublicKey),
	}
	ctx := must(b.Contexts())
	args := `{"prompt":"describe it","$files":[{"name":"a.txt","mime":"text/plain","size":3,"cid":"` + fileCID + `"}]}`
	goal := "invoke capability image.caption"
	return &tsir.TaskDoc{Version: tsir.VersionPair{Major: 1}, Tasks: []tsir.Task{{
		Intent:   tsir.Intent{Summary: goal, Body: goal},
		Requires: []tsir.Require{{ID: "image.caption", Type: "capability", Necessity: "must"}},
		Contexts: append([]tsir.Context{{Key: "args", Value: args, Format: "json"}}, ctx...),
	}}}, b
}

func cmdBodies() {
	c := identity.SuiteController()
	at := uint64(1767225600000)
	out := map[string]any{"suite_aid": c.AID(), "suite_kel": hx(must(identity.MarshalKEL(c.KEL()))), "at": at, "metadata": goldenMetadata}

	// DELEGATE-3
	doc := &tsir.TaskDoc{Version: tsir.VersionPair{Major: 1}, Tasks: []tsir.Task{{Intent: tsir.Intent{Summary: "golden task", Body: "describe the image"}}}}
	must(0, doc.Sign(c))
	raw := must(coredet.Marshal(*doc))
	req := &delegation.DelegateReq{TaskDoc: raw, Envelope: doc.Envelope, InteractionID: "ix-golden-1", Attachments: goldenAtts(), ContextID: "ctx-golden-1", Metadata: []byte(goldenMetadata)}
	b := must(req.Marshal())
	kel := must(identity.MarshalKEL(c.KEL()))
	withTD := func(td []byte) []byte { return edit(b, 1, td) }
	stray := edit(raw, 4, []any{map[uint64]any{2: "stray", 10: map[uint64]any{1: "golden task", 3: "describe the image"}}})
	indef := append(append([]byte{0xbf}, raw[1:]...), 0xff)
	changed := bytes.Replace(raw, []byte("describe the image"), []byte("describe the imagf"), 1)
	decDel := func(b []byte) error { _, err := delegation.UnmarshalDelegateReq(b); return err }
	out["delegate"] = map[string]any{
		"taskdoc": hx(raw), "wire": hx(b), "envelope_sig": hx(doc.Envelope.Sig), "taskdoc_cid": must(doc.CID()),
		"changed_taskdoc_wire": hx(withTD(changed)),
		"refused": negs([]neg{
			n("retired key 3", edit(b, 3, kel)), n("retired key 6", edit(b, 6, []byte{0xa0})), n("no key 4", edit(b, 4, absentKey)),
			n("unassigned key 9", edit(b, 9, nil)), n("taskdoc unassigned key 5", withTD(edit(raw, 5, nil))),
			n("task unassigned key 2", withTD(stray)), n("taskdoc indefinite", withTD(indef)),
		}, decDel),
	}

	// CHATMSG-3
	frame := &delegation.ChatMsg{Kind: delegation.ChatStreamPreview, Body: "the caption so far", StreamSeq: 1767225600123, StreamAtMS: 1767225600000,
		ReasoningBody: "weighing the second approach", ReasoningStreamAtMS: 1767225599000, MsgID: "p-golden-1", Omitted: 1024, ReasoningOmitted: 2048, Answers: "m-golden-1"}
	text := &delegation.ChatMsg{Kind: delegation.ChatText, Body: "hello", Attachments: goldenAtts(), MsgID: "m-golden-2", Metadata: []byte(goldenMetadata)}
	fb, tb := must(frame.Marshal()), must(text.Marshal())
	decMsg := func(b []byte) error { _, err := delegation.UnmarshalChatMsg(b); return err }
	var cm []neg
	for _, k := range []uint64{4, 5, 6, 7, 11, 12, 13} {
		var v any = uint64(1)
		if k == 6 || k == 13 {
			v = "x"
		}
		cm = append(cm, n("text with key "+string(rune('0'+k/10))+string(rune('0'+k%10)), edit(tb, k, v)))
	}
	cm = append(cm, n("end_accept", edit(tb, 1, "end_accept")), n("kind texu", bytes.Replace(tb, []byte("text"), []byte("texu"), 1)),
		n("unassigned key 8", edit(tb, 8, nil)), n("preview key 8", edit(fb, 8, nil)), n("preview key 14", edit(fb, 14, uint64(1))))
	badPrev := []neg{n("attachments", edit(fb, 3, goldenAtts())), n("metadata", edit(fb, 10, []byte(goldenMetadata))), n("no key 13", edit(fb, 13, absentKey)), n("no key 4", edit(fb, 4, absentKey))}
	for i := range badPrev {
		m, err := delegation.UnmarshalChatMsg(unhex(badPrev[i].Hex))
		badPrev[i].GoRefused = err == nil && delegation.ValidatePreview(m) != nil
	}
	out["message"] = map[string]any{"preview": hx(fb), "text": hx(tb), "valid_preview": delegation.ValidatePreview(frame) == nil, "refused": negs(cm, decMsg), "bad_preview": badPrev}

	// VEC-STATUS-1
	sm := &delegation.StatusMsg{State: delegation.StateInputRequired, Text: "need the source file", Metadata: []byte(goldenMetadata), At: at}
	out["status"] = map[string]any{"wire": hx(must(sm.Marshal()))}

	// RESULT-3 (the EV2-1 receipt comes from the ANetCore testdata)
	core := os.Getenv("ANETCORE_DIR")
	if core == "" {
		core = "/data/projs/anet-ref/ANetCore"
	}
	var raw2 map[string]map[string]any
	var all map[string]json.RawMessage
	must(0, json.Unmarshal(must(os.ReadFile(filepath.Join(core, "evidence/testdata/vec-ev2-1.json"))), &all))
	raw2 = map[string]map[string]any{}
	for _, k := range []string{"task", "receipt"} {
		var m map[string]any
		must(0, json.Unmarshal(all[k], &m))
		raw2[k] = m
	}
	ixS := raw2["task"]["ix"].(string)
	tdB := unhex(raw2["task"]["taskdoc"].(string))
	delB := unhex(raw2["task"]["deliverable"].(string))
	day := uint64(raw2["task"]["completed_day"].(float64))
	wire := unhex(raw2["receipt"]["wire"].(string))
	reply := &delegation.ReplyMsg{Kind: delegation.ChatText, Body: "a cat on a red chair", Attachments: goldenAtts(), MsgID: "m-golden-3"}
	rr := &delegation.ResultResp{Status: delegation.StatusDone, Deliverable: delB, Receipt: wire, Metadata: []byte(goldenMetadata), Reply: reply}
	rb := must(rr.Marshal())
	replyB := must(coredet.Marshal(reply))
	withReply := func(r []byte) []byte { return edit(rb, 6, cbor.RawMessage(r)) }
	decRes := func(b []byte) error { _, err := delegation.UnmarshalResultResp(b); return err }
	rcases := []neg{n("retired key 4", edit(rb, 4, []byte{0xa0})), n("unassigned key 7", edit(rb, 7, nil)), n("no key 1", edit(rb, 1, absentKey)),
		n("status queued", edit(rb, 1, delegation.StatusQueued)), n("reply on failed", edit(rb, 1, delegation.StatusFailed)),
		n("reply end_request", withReply(edit(replyB, 1, delegation.ChatEndRequest))), n("reply no key 9", withReply(edit(replyB, 9, absentKey)))}
	for _, k := range []uint64{4, 5, 6, 7, 8, 10, 11, 12, 13} {
		var v any = uint64(1)
		if k == 6 || k == 13 {
			v = "x"
		}
		rcases = append(rcases, n("reply key "+string(rune('0'+k/10))+string(rune('0'+k%10)), withReply(edit(replyB, k, v))))
	}
	var other tsir.TaskDoc
	must(0, coredet.Unmarshal(tdB, &other))
	other.Tasks[0].Intent.Body = "caption another image"
	out["result"] = map[string]any{"wire": hx(rb), "reply": hx(replyB), "cid": anetcid.MustSum(rb), "ix": ixS, "taskdoc": hx(tdB), "deliverable": hx(delB),
		"completed_day": day, "receipt": hx(wire), "other_taskdoc": hx(must(coredet.Marshal(other))), "refused": negs(rcases, decRes)}

	// TASKDOC-3
	const fileCID = "bafkreif2pall7dybz7vecqka3zo24irdwabwdi4wc55jznaq75q7eaavvu"
	td, bind := taskdoc3(fileCID)
	tdRaw := must(coredet.Marshal(td))
	changedCID := must(anetcid.SumRaw([]byte("abd")))
	td2, _ := taskdoc3(changedCID)
	var bad []neg
	mk := func(name string, f func(c []tsir.Context) []tsir.Context) {
		d, _ := taskdoc3(fileCID)
		d.Tasks[0].Contexts = f(d.Tasks[0].Contexts)
		raw := must(coredet.Marshal(d))
		bad = append(bad, neg{Name: name, Hex: hx(raw), GoRefused: delegation.CheckTaskBinding(d) != nil})
	}
	drop := func(key string) func([]tsir.Context) []tsir.Context {
		return func(c []tsir.Context) []tsir.Context {
			var o []tsir.Context
			for _, x := range c {
				if x.Key != key {
					o = append(o, x)
				}
			}
			return o
		}
	}
	set := func(key string, f func(*tsir.Context)) func([]tsir.Context) []tsir.Context {
		return func(c []tsir.Context) []tsir.Context {
			for i := range c {
				if c[i].Key == key {
					f(&c[i])
				}
			}
			return c
		}
	}
	mk("no nonce", drop(delegation.ContextNonce))
	mk("no requester_commit", drop(delegation.ContextRequesterCommit))
	mk("no review_key", drop(delegation.ContextReviewKey))
	mk("nonce open", set(delegation.ContextNonce, func(x *tsir.Context) { x.Visibility = "open" }))
	mk("nonce NUL", set(delegation.ContextNonce, func(x *tsir.Context) { x.Value = "a\x00b" }))
	mk("review_key padded", set(delegation.ContextReviewKey, func(x *tsir.Context) { x.Value += "=" }))
	mk("requester_commit short", set(delegation.ContextRequesterCommit, func(x *tsir.Context) { x.Value = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" }))
	mk("nonce src", set(delegation.ContextNonce, func(x *tsir.Context) { x.Src = "elsewhere" }))
	mk("nonce format json", set(delegation.ContextNonce, func(x *tsir.Context) { x.Format = "json" }))
	out["taskdoc"] = map[string]any{"wire": hx(tdRaw), "request_cid": anetcid.MustSum(tdRaw), "changed_file_cid": changedCID,
		"changed_request_cid": anetcid.MustSum(must(coredet.Marshal(td2))), "nonce": bind.Nonce, "requester_commit": hx(bind.RequesterCommit),
		"review_key": hx(bind.ReviewKey), "task_cid": must(td.CID()), "bad_binding": bad,
		"ix_commit_ix_golden_1": hx(must(bind.IXCommit("ix-golden-1")))}
	emit(out)
}
