package tavernescrow

import (
	"chain"
	"chain/banker"
	"strings"
	"testing"

	"gno.land/p/nt/avl/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	payee = address("g1jg8mtutu9khhfwc4nxmuhcpftf0pajdhfvsqf5")
	payer = address("g1u7y667z64x2h7vc6fmpcprgey4ck233jaww9zq")
	other = address("g1ecely4gjy0yl6s9kt409ll330q9hk2lj9ls3ec")
)

const spec = "Concept:1000000|Build:2000000|Launch:500000" // 3.5 GNOT

func reset() {
	invoices = avl.NewTree()
	byParty = avl.NewTree()
	nextID = 1
	totalPaid = 0
	totalBack = 0
}

func bal(a address) int64 {
	return banker.NewReadonlyBanker().GetCoin(a, "ugnot")
}

// realmBal is what the realm holds, which must always match what the
// invoices say is escrowed.
func realmBal(cur realm) int64 { return bal(realmAddr()) }

func realmAddr() address { return chain.PackageAddress("gno.land/r/arknet/tavernescrow") }

func create(cur realm) int {
	return CreateInvoice(cross(cur), payer, "Logo and brand kit", "Two revision rounds", spec, 14)
}

func fund(cur realm, id int) {
	inv := mustGet(id)
	// The payer's wallet pays the realm, then the call runs with that send.
	testing.IssueCoins(payer, chain.NewCoins(chain.NewCoin("ugnot", inv.Total)))
	testing.SetOriginSend(chain.NewCoins(chain.NewCoin("ugnot", inv.Total)))
	sendToRealm(cur, inv.Total)
	Fund(cross(cur), id)
	testing.SetOriginSend(nil)
}

// sendToRealm moves coins from the payer to the realm the way the chain does
// before the call body runs.
func sendToRealm(cur realm, amt int64) {
	testing.IssueCoins(realmAddr(), chain.NewCoins(chain.NewCoin("ugnot", amt)))
}

func mustPanic(t *testing.T, rlm realm, contains string, f func()) {
	t.Helper()
	uassert.AbortsContains(t, rlm, contains, f)
}

func TestCreateInvoice(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	if id != 1 || InvoiceCount() != 1 {
		t.Fatalf("expected first invoice id 1, got %d", id)
	}
	inv := mustGet(1)
	if inv.Total != 3500000 || len(inv.Milestones) != 3 {
		t.Fatalf("bad total or milestones: %d %d", inv.Total, len(inv.Milestones))
	}
	if inv.Payee != payee || inv.Payer != payer {
		t.Fatalf("wrong parties")
	}
	if status(inv) != "💬 Awaiting payment" {
		t.Fatalf("unexpected status %s", status(inv))
	}
}

func TestCreateValidation(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	mustPanic(t, cur, "different addresses", func() { CreateInvoice(cross(cur), payee, "x", "", spec, 7) })
	mustPanic(t, cur, "valid address", func() { CreateInvoice(cross(cur), address("nope"), "x", "", spec, 7) })
	mustPanic(t, cur, "title must be", func() { CreateInvoice(cross(cur), payer, "  ", "", spec, 7) })
	mustPanic(t, cur, "termDays", func() { CreateInvoice(cross(cur), payer, "x", "", spec, 0) })
	mustPanic(t, cur, "termDays", func() { CreateInvoice(cross(cur), payer, "x", "", spec, 366) })
	mustPanic(t, cur, "milestones are empty", func() { CreateInvoice(cross(cur), payer, "x", "", "", 7) })
	mustPanic(t, cur, "Title:amount", func() { CreateInvoice(cross(cur), payer, "x", "", "NoAmount", 7) })
	mustPanic(t, cur, "positive", func() { CreateInvoice(cross(cur), payer, "x", "", "A:0", 7) })
	mustPanic(t, cur, "positive", func() { CreateInvoice(cross(cur), payer, "x", "", "A:-5", 7) })
	mustPanic(t, cur, "too many", func() {
		CreateInvoice(cross(cur), payer, "x", "", strings.Repeat("A:1|", 10)+"A:1", 7)
	})
	if InvoiceCount() != 0 {
		t.Fatalf("failed creations must not use ids")
	}
}

func TestFundExactAmountOnly(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)

	testing.SetRealm(testing.NewUserRealm(other))
	mustPanic(t, cur, "only the payer", func() { Fund(cross(cur), id) })

	testing.SetRealm(testing.NewUserRealm(payer))
	testing.SetOriginSend(chain.NewCoins(chain.NewCoin("ugnot", 3499999)))
	mustPanic(t, cur, "send exactly", func() { Fund(cross(cur), id) })
	testing.SetOriginSend(chain.NewCoins(chain.NewCoin("ugnot", 3500001)))
	mustPanic(t, cur, "send exactly", func() { Fund(cross(cur), id) })
	testing.SetOriginSend(chain.NewCoins(chain.NewCoin("uatom", 3500000)))
	mustPanic(t, cur, "send exactly", func() { Fund(cross(cur), id) })
	testing.SetOriginSend(nil)

	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)
	inv := mustGet(id)
	if !funded(inv) || inv.Deadline != inv.FundedAt+14*86400 {
		t.Fatalf("funding did not start the deadline clock")
	}
	if Escrowed(id) != 3500000 {
		t.Fatalf("escrowed %d", Escrowed(id))
	}
	testing.SetRealm(testing.NewUserRealm(payer))
	mustPanic(t, cur, "already funded", func() { Fund(cross(cur), id) })
}

func TestHappyPath(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)
	before := bal(payee)

	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "Three logo concepts attached")
	testing.SetRealm(testing.NewUserRealm(payer))
	Approve(cross(cur), id, 1)
	if bal(payee)-before != 1000000 {
		t.Fatalf("payee should hold 1000000 more, got %d", bal(payee)-before)
	}

	for n := 2; n <= 3; n++ {
		testing.SetRealm(testing.NewUserRealm(payee))
		Deliver(cross(cur), id, n, "done")
		testing.SetRealm(testing.NewUserRealm(payer))
		Approve(cross(cur), id, n)
	}
	inv := mustGet(id)
	if bal(payee)-before != 3500000 {
		t.Fatalf("payee should hold the full total, got %d", bal(payee)-before)
	}
	if status(inv) != "🎉 Complete" || Escrowed(id) != 0 || totalPaid != 3500000 {
		t.Fatalf("invoice should be complete: %s %d %d", status(inv), Escrowed(id), totalPaid)
	}
	if realmBal(cur) != 0 {
		t.Fatalf("realm should hold nothing, holds %d", realmBal(cur))
	}
}

func TestOnlyRightPartyCanAct(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)

	testing.SetRealm(testing.NewUserRealm(payer))
	mustPanic(t, cur, "only the payee", func() { Deliver(cross(cur), id, 1, "x") })
	testing.SetRealm(testing.NewUserRealm(other))
	mustPanic(t, cur, "only the payee", func() { Deliver(cross(cur), id, 1, "x") })

	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "done")

	testing.SetRealm(testing.NewUserRealm(payee))
	mustPanic(t, cur, "only the payer", func() { Approve(cross(cur), id, 1) })
	testing.SetRealm(testing.NewUserRealm(other))
	mustPanic(t, cur, "only the payer", func() { Approve(cross(cur), id, 1) })
	mustPanic(t, cur, "only the payer", func() { Reject(cross(cur), id, 1, "no") })
	mustPanic(t, cur, "only the payee", func() { Claim(cross(cur), id, 1) })
	mustPanic(t, cur, "only the payer", func() { Refund(cross(cur), id) })
	mustPanic(t, cur, "only the payee or the payer", func() { Cancel(cross(cur), id) })
}

func TestStateOrderIsEnforced(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payee))
	mustPanic(t, cur, "not active", func() { Deliver(cross(cur), id, 1, "too early") })
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)

	testing.SetRealm(testing.NewUserRealm(payer))
	mustPanic(t, cur, "not been delivered", func() { Approve(cross(cur), id, 1) })
	testing.SetRealm(testing.NewUserRealm(payee))
	mustPanic(t, cur, "milestone number", func() { Deliver(cross(cur), id, 0, "x") })
	mustPanic(t, cur, "milestone number", func() { Deliver(cross(cur), id, 4, "x") })
	Deliver(cross(cur), id, 1, "first")
	mustPanic(t, cur, "not waiting for delivery", func() { Deliver(cross(cur), id, 1, "twice") })
	testing.SetRealm(testing.NewUserRealm(payer))
	Approve(cross(cur), id, 1)
	mustPanic(t, cur, "not been delivered", func() { Approve(cross(cur), id, 1) }) // no double pay
	if totalPaid != 1000000 {
		t.Fatalf("double release, paid %d", totalPaid)
	}
}

func TestRejectAndRework(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)
	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "v1")
	testing.SetRealm(testing.NewUserRealm(payer))
	mustPanic(t, cur, "give a reason", func() { Reject(cross(cur), id, 1, "") })
	Reject(cross(cur), id, 1, "Logo is blurry")
	m := mustGet(id).Milestones[0]
	if m.State != MilestonePending || m.Rejections != 1 || m.Note != "Logo is blurry" {
		t.Fatalf("reject did not reset the milestone")
	}
	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "v2")
	testing.SetRealm(testing.NewUserRealm(payer))
	Approve(cross(cur), id, 1)
	if mustGet(id).Milestones[0].State != MilestoneReleased {
		t.Fatalf("milestone should be released after rework")
	}
}

func TestRejectLimit(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)
	for i := 0; i < 3; i++ {
		testing.SetRealm(testing.NewUserRealm(payee))
		Deliver(cross(cur), id, 1, "try")
		testing.SetRealm(testing.NewUserRealm(payer))
		Reject(cross(cur), id, 1, "not yet")
	}
	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "fourth try")
	testing.SetRealm(testing.NewUserRealm(payer))
	mustPanic(t, cur, "already rejected", func() { Reject(cross(cur), id, 1, "again") })
	Approve(cross(cur), id, 1)
}

func TestClaimAfterSilence(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)
	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "done")
	mustPanic(t, cur, "still has until", func() { Claim(cross(cur), id, 1) })

	// 7 days at 5 seconds a block
	testing.SkipHeights(7*24*60*60/5 + 1)
	before := bal(payee)
	Claim(cross(cur), id, 1)
	if bal(payee)-before != 1000000 {
		t.Fatalf("claim should pay 1000000, paid %d", bal(payee)-before)
	}
	// payer can no longer reject something already paid
	testing.SetRealm(testing.NewUserRealm(payer))
	mustPanic(t, cur, "not been delivered", func() { Reject(cross(cur), id, 1, "late") })
}

func TestRejectAfterWindowIsRefused(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)
	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "done")
	testing.SkipHeights(7*24*60*60/5 + 1)
	testing.SetRealm(testing.NewUserRealm(payer))
	mustPanic(t, cur, "review window has closed", func() { Reject(cross(cur), id, 1, "too late") })
}

func TestRefundAfterDeadline(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)
	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "only this one")
	testing.SetRealm(testing.NewUserRealm(payer))
	mustPanic(t, cur, "still has until", func() { Refund(cross(cur), id) })

	testing.SkipHeights(14*24*60*60/5 + 1)
	before := bal(payer)
	Refund(cross(cur), id)
	// milestones 2 and 3 were never delivered: 2.5 GNOT back
	if bal(payer)-before != 2500000 {
		t.Fatalf("refund should be 2500000, got %d", bal(payer)-before)
	}
	inv := mustGet(id)
	if inv.Milestones[0].State != MilestoneDelivered || inv.Milestones[1].State != MilestoneRefunded {
		t.Fatalf("wrong milestone states after refund")
	}
	if Escrowed(id) != 1000000 {
		t.Fatalf("delivered milestone should stay escrowed, got %d", Escrowed(id))
	}
	mustPanic(t, cur, "nothing to refund", func() { Refund(cross(cur), id) })

	// the payee can still collect the delivered milestone after the window
	testing.SkipHeights(7*24*60*60/5 + 1)
	testing.SetRealm(testing.NewUserRealm(payee))
	Claim(cross(cur), id, 1)
	if Escrowed(id) != 0 || realmBal(cur) != 0 {
		t.Fatalf("everything should be settled: %d %d", Escrowed(id), realmBal(cur))
	}
}

func TestCancelBeforeFunding(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(other))
	mustPanic(t, cur, "only the payee or the payer", func() { Cancel(cross(cur), id) })
	testing.SetRealm(testing.NewUserRealm(payer))
	Cancel(cross(cur), id)
	if status(mustGet(id)) != "🚫 Cancelled" {
		t.Fatalf("expected cancelled")
	}
	testing.SetOriginSend(chain.NewCoins(chain.NewCoin("ugnot", 3500000)))
	mustPanic(t, cur, "cancelled", func() { Fund(cross(cur), id) })
	testing.SetOriginSend(nil)
}

func TestPayeeCancelRefundsPayer(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)
	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "done")
	testing.SetRealm(testing.NewUserRealm(payer))
	Approve(cross(cur), id, 1)
	mustPanic(t, cur, "only be cancelled by the payee", func() { Cancel(cross(cur), id) })

	before := bal(payer)
	testing.SetRealm(testing.NewUserRealm(payee))
	Cancel(cross(cur), id)
	if bal(payer)-before != 2500000 {
		t.Fatalf("payer should get 2500000 back, got %d", bal(payer)-before)
	}
	if realmBal(cur) != 0 || totalBack != 2500000 {
		t.Fatalf("realm should be empty: %d, refunded %d", realmBal(cur), totalBack)
	}
	mustPanic(t, cur, "already cancelled", func() { Cancel(cross(cur), id) })
}

func TestInvoicesAreIndependent(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	a := create(cur)
	testing.SetRealm(testing.NewUserRealm(payee))
	b := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, a)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, b)
	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), a, 1, "a1")
	testing.SetRealm(testing.NewUserRealm(payer))
	Approve(cross(cur), a, 1)
	if Escrowed(a) != 2500000 || Escrowed(b) != 3500000 {
		t.Fatalf("invoices leaked into each other: %d %d", Escrowed(a), Escrowed(b))
	}
	if realmBal(cur) != Escrowed(a)+Escrowed(b) {
		t.Fatalf("realm balance %d does not match escrowed %d", realmBal(cur), Escrowed(a)+Escrowed(b))
	}
}

func TestMarkdownInjectionIsEscaped(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(payee))
	CreateInvoice(cross(cur), payer, "[click](https://evil.example) <script>", "# big | table", "Phase one:1000|<img src=x>:5", 7)
	out := Render("invoice/1")
	if strings.Contains(out, "[click](https://evil") || strings.Contains(out, "<script>") || strings.Contains(out, "<img src=x>") {
		t.Fatalf("unescaped user text in page:\n%s", out)
	}
	if !strings.Contains(out, "\\[click\\]\\(https") {
		t.Fatalf("expected escaped title in page:\n%s", out)
	}
	home := Render("")
	if strings.Contains(home, "<script>") {
		t.Fatalf("unescaped title on home page")
	}
}

func TestRenderPages(cur realm, t *testing.T) {
	reset()
	empty := Render("")
	if !strings.Contains(empty, "No invoices yet") || !strings.Contains(empty, "Tavern Tab") {
		t.Fatalf("empty home page is wrong:\n%s", empty)
	}

	testing.SetRealm(testing.NewUserRealm(payee))
	id := create(cur)
	testing.SetRealm(testing.NewUserRealm(payer))
	fund(cur, id)
	testing.SetRealm(testing.NewUserRealm(payee))
	Deliver(cross(cur), id, 1, "Three concepts")
	home := Render("")
	for _, want := range []string{"Logo and brand kit", "In escrow", "3.5 GNOT", ":invoice/1"} {
		if !strings.Contains(home, want) {
			t.Fatalf("home page misses %q:\n%s", want, home)
		}
	}
	page := Render("invoice/1")
	for _, want := range []string{"Invoice #1", "Concept", "Delivered, in review", "Approve", "Three concepts", "0% paid", "History"} {
		if !strings.Contains(page, want) {
			t.Fatalf("invoice page misses %q:\n%s", want, page)
		}
	}
	party := Render("party/" + string(payer))
	if !strings.Contains(party, "Logo and brand kit") || !strings.Contains(party, "Payer") {
		t.Fatalf("party page is wrong:\n%s", party)
	}
	if !strings.Contains(Render("invoice/99"), "no invoice") || !strings.Contains(Render("nope"), "Not found") || !strings.Contains(Render("party/zzz"), "not a valid address") {
		t.Fatalf("missing pages must say so")
	}
}

func TestFormatting(t *testing.T) {
	cases := map[int64]string{0: "0 GNOT", 1: "0.000001 GNOT", 1000000: "1 GNOT", 1500000: "1.5 GNOT", 12345678: "12.345678 GNOT"}
	for in, want := range cases {
		if got := gnot(in); got != want {
			t.Fatalf("gnot(%d) = %q, want %q", in, got, want)
		}
	}
	if pad(42) != "00000042" {
		t.Fatalf("pad broken")
	}
	if esc("a_b*c") != "a\\_b\\*c" {
		t.Fatalf("esc broken: %s", esc("a_b*c"))
	}
}
