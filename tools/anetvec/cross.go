package main

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"flag"
	"os"
	"time"

	"github.com/ANetResearch/ANetCore/anetcid"
	"github.com/ANetResearch/ANetCore/coredet"
	"github.com/ANetResearch/ANetCore/delegation"
	"github.com/ANetResearch/ANetCore/evidence"
	"github.com/ANetResearch/ANetCore/identity"
	"github.com/ANetResearch/ANetCore/tsir"
)

type tMsg struct {
	From string `json:"from"`
	Body string `json:"body"`
}
type tV2 struct {
	V        int    `json:"v"`
	Nonce    string `json:"nonce"`
	Messages []tMsg `json:"messages"`
}

// signbodies: a Go identity signs a delegation (TaskDoc + envelope) and a completion (receipt) the Swift node must verify.
func cmdSignBodies(args []string) {
	fs := flag.NewFlagSet("signbodies", flag.ExitOnError)
	now := fs.Uint64("now", uint64(time.Now().UnixMilli()), "unix ms")
	fs.Parse(args)
	ctl, _ := agent("gosign", *now-60000)
	nonce := base64.RawURLEncoding.EncodeToString(seedOf("gosign", "nonce")[:16])
	rc := must(evidence.RequesterCommit(ctl.AID(), seedOf("gosign", "rsalt")))
	b := &delegation.TaskBinding{Nonce: nonce, RequesterCommit: rc, ReviewKey: ed25519.NewKeyFromSeed(seedOf("gosign", "review")).Public().(ed25519.PublicKey)}
	doc := &tsir.TaskDoc{Version: tsir.VersionPair{Major: 1}, Tasks: []tsir.Task{{
		Intent: tsir.Intent{Summary: "caption", Body: "describe the image 你好"}, Contexts: must(b.Contexts())}}}
	must(0, doc.Sign(ctl))
	raw := must(coredet.Marshal(*doc))
	ix := "ix-gosign-1"
	req := &delegation.DelegateReq{TaskDoc: raw, Envelope: doc.Envelope, InteractionID: ix}
	delWire := must(req.Marshal())
	tr := must(json.Marshal(tServ(nonce)))
	day := *now / 86_400_000
	body := &evidence.ReceiptBody{IXCommit: must(b.IXCommit(ix)), RequesterCommit: b.RequesterCommit, ReviewKey: b.ReviewKey, Provider: ctl.AID(),
		RequestCID: anetcid.MustSum(raw), ResultCID: anetcid.MustSum(tr), CompletedDay: day}
	rw := must(body.Sign(ctl))
	rwire := must(rw.Marshal())
	res := &delegation.ResultResp{Status: delegation.StatusDone, Deliverable: tr, Receipt: rwire}
	emit(map[string]any{"aid": ctl.AID(), "kel": hx(must(identity.MarshalKEL(ctl.KEL()))), "now": *now, "ix": ix, "nonce": nonce,
		"taskdoc": hx(raw), "delegate": hx(delWire), "deliverable": hx(tr), "result": hx(must(res.Marshal())), "day": day})
}

func tServ(nonce string) tV2 {
	return tV2{V: 2, Nonce: nonce, Messages: []tMsg{{From: "requester", Body: "a <b> & \"c\"   你好"}, {From: "provider", Body: "ok"}}}
}

func cmdVerifyDelegate(args []string) {
	fs := flag.NewFlagSet("verifydelegate", flag.ExitOnError)
	kel := fs.String("kel", "", "hex requester KEL")
	wire := fs.String("wire", "", "hex anet.delegate/1 body")
	now := fs.Uint64("now", 0, "unix ms")
	fs.Parse(args)
	r, err := delegation.UnmarshalDelegateReq(unhex(*wire))
	if err != nil {
		emit(map[string]any{"ok": false, "error": err.Error()})
		os.Exit(2)
	}
	ks := must(identity.UnmarshalKEL(unhex(*kel)))
	aid, td, _, err := delegation.VerifyDelegateReqWithKEL(r, ks, *now)
	if err != nil {
		emit(map[string]any{"ok": false, "error": err.Error()})
		os.Exit(2)
	}
	_, berr := delegation.ReadTaskBinding(td)
	emit(map[string]any{"ok": true, "requester": aid, "goal": delegation.TaskGoal(td), "interaction": r.InteractionID, "binding_ok": berr == nil})
}

func cmdVerifyResult(args []string) {
	fs := flag.NewFlagSet("verifyresult", flag.ExitOnError)
	kel := fs.String("kel", "", "hex provider KEL")
	wire := fs.String("wire", "", "hex anet.result/1 body")
	ix := fs.String("ix", "", "interaction id")
	td := fs.String("taskdoc", "", "hex TaskDoc sent")
	provider := fs.String("provider", "", "provider AID")
	day := fs.Uint64("day", 0, "UTC day")
	now := fs.Uint64("now", 0, "unix ms")
	fs.Parse(args)
	r, err := delegation.UnmarshalResultResp(unhex(*wire))
	if err != nil {
		emit(map[string]any{"ok": false, "error": err.Error()})
		os.Exit(2)
	}
	ks := must(identity.UnmarshalKEL(unhex(*kel)))
	rc, err := delegation.VerifyResultForRequest(r, ks, delegation.ResultCheck{IX: *ix, Provider: *provider, TaskDoc: unhex(*td), DelegatedDay: *day, Today: *day}, *now)
	if err != nil {
		emit(map[string]any{"ok": false, "error": err.Error()})
		os.Exit(2)
	}
	emit(map[string]any{"ok": true, "provider": rc.Provider, "result_cid": rc.ResultCID, "deliverable_sha256": hx(func() []byte { h := sha256.Sum256(r.Deliverable); return h[:] }())})
}
