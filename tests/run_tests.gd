# 自前のテストランナー(D-19)。godot --headless --script res://tests/run_tests.gd で動かす。
# test_ で始まる関数を順に呼び、空文字なら成功、それ以外は失敗の理由。1 件でも失敗なら終了コード 1。
extends SceneTree

const B := preload("res://core/balance.gd")
const S := preload("res://core/strings.gd")
const Rng := preload("res://core/rng.gd")
const Deck := preload("res://core/deck.gd")
const RunState := preload("res://core/run_state.gd")
const RunStats := preload("res://core/run_stats.gd")
const Ach := preload("res://core/achievements.gd")
const Progress := preload("res://core/progress.gd")
const DayIndex := preload("res://core/day_index.gd")
const ShareText := preload("res://core/share_text.gd")
const Codec := preload("res://core/save_codec.gd")
const SaveStore := preload("res://save/save_store.gd")
const Fx := preload("res://tests/fixtures.gd")
const PlayLayout := preload("res://ui/layout/play_layout.gd")
const Tokens := preload("res://ui/theme/tokens.gd")
const Kit := preload("res://ui/kit.gd")
const Sfx := preload("res://audio/sfx.gd")
const Bgm := preload("res://audio/bgm.gd")
const PlayScreen := preload("res://ui/screens/play.gd")
const ResultScreen := preload("res://ui/screens/result.gd")
const SettingsScreen := preload("res://ui/screens/settings.gd")
const TitleScreen := preload("res://ui/screens/title.gd")
const AchievementsScreen := preload("res://ui/screens/achievements.gd")
const RecordsScreen := preload("res://ui/screens/records.gd")
const CollectionScreen := preload("res://ui/screens/collection.gd")
const HowtoScreen := preload("res://ui/screens/howto.gd")
const ReviewScreen := preload("res://ui/screens/review.gd")
const ChallengeCodec := preload("res://core/challenge_codec.gd")
const ChallengeScreen := preload("res://ui/screens/challenge.gd")
const DoubleUp := preload("res://core/double_up.gd")
const TriPeaks := preload("res://core/tripeaks_rules.gd")
const TriPeaksScreen := preload("res://ui/screens/tripeaks.gd")
const SaveDataScreen := preload("res://ui/screens/save_data.gd")
const ToastPart := preload("res://ui/parts/toast.gd")
const BJ := preload("res://core/bj_rules.gd")
const CasinoTable := preload("res://ui/screens/casino_table.gd")
const BlackjackScreen := preload("res://ui/screens/blackjack.gd")
const Main := preload("res://ui/main.gd")
const Poker := preload("res://core/poker_rules.gd")
const PokerScreen := preload("res://ui/screens/poker.gd")
const Invite := preload("res://core/invite_codec.gd")
const BrowserBridge := preload("res://net/browser_bridge.gd")
const NetMsg := preload("res://core/net_message.gd")
const VersusState := preload("res://core/versus_state.gd")
const Transport := preload("res://net/transport.gd")
const Session := preload("res://net/versus_session.gd")
const RoomScreen := preload("res://ui/screens/room.gd")
const VersusResultScreen := preload("res://ui/screens/versus_result.gd")

const FONT_PATH := "res://assets/fonts/NotoSansJP-Variable.ttf"
const STRINGS_PATH := "res://core/strings.gd"
const TEST_SAVE := "user://ll_test_save.json"


# AC-28: 書けない保存先の代わり。
class FailStore extends SaveStore:
	func _write_to(_file_path: String, _text: String) -> bool:
		return false


# Web の保存の置き場(localStorage)の代わり。キー → 文字。
class WebStore extends SaveStore:
	var box := {}

	func _web_get(key: String):
		return box.get(key)

	func _web_set(key: String, text: String) -> bool:
		box[key] = text
		return true


# AC-35: 通信を使わない代わりの通信。同じ処理の中で、指紋を合言葉にして相手を見つけ、poll のたびに届ける。
# hub は {"n": 作った接続の数, 指紋の 16 進: [transport, link]} を、つなぐ者どうしで共有する。
class LoopTransport extends Transport:
	var hub: Dictionary
	var peers := {}
	var queue := []

	func _init(shared: Dictionary) -> void:
		hub = shared

	func _items() -> Dictionary:
		hub["n"] = hub.get("n", 0) + 1
		var fp := PackedByteArray()
		for i in Invite.FP_SIZE:
			fp.append((i * 7 + hub["n"]) % 256)
		return {"fp": fp, "derived": false, "ufrag": "Ab+/", "pwd": "abcdefghijklmnopqrstuv+/",
			"cands": [{"type": Invite.CAND_SRFLX, "ip": [203, 0, 113, hub["n"]], "port": 50000}]}

	func make_invite(link: int) -> bool:
		queue.append(["described", link, _items()])
		return true

	func make_answer(link: int, _invite: Dictionary) -> bool:
		var items := _items()
		hub[items["fp"].hex_encode()] = [self, link]
		queue.append(["described", link, items])
		return true

	func take_answer(link: int, answer: Dictionary) -> bool:
		var other = hub.get(answer["fp"].hex_encode())
		if other == null:
			return false
		peers[link] = other
		other[0].peers[other[1]] = [self, link]
		queue.append(["opened", link])
		other[0].queue.append(["opened", other[1]])
		return true

	func send(link: int, text: String) -> bool:
		if not peers.has(link):
			return false
		peers[link][0].queue.append(["received", peers[link][1], text])
		return true

	func drop(link: int) -> void:
		if peers.has(link):
			var other = peers[link]
			peers.erase(link)
			if other[0].peers.erase(other[1]):
				other[0].queue.append(["closed", other[1]])

	func poll() -> void:
		var batch := queue
		queue = []
		for e in batch:
			match e[0]:
				"described":
					described.emit(e[1], e[2])
				"opened":
					opened.emit(e[1])
				"received":
					if peers.has(e[1]):
						received.emit(e[1], e[2])
				"closed":
					closed.emit(e[1])


# 追補 1: 決めた並びの山札で配る卓。
class FixedBlackjack extends BlackjackScreen:
	var fixed: PackedInt32Array

	func _new_deck() -> PackedInt32Array:
		return fixed


class FixedPoker extends PokerScreen:
	var fixed: PackedInt32Array

	func _new_deck() -> PackedInt32Array:
		return fixed


# 実行時エラー(警告は除く)を数える。Godot 4.7.2 で Logger が script のエラーを受け取ることは、試して確かめた(2026-11-16)
class ErrorCounter extends Logger:
	var errors := 0

	func _log_error(_function: String, _file: String, _line: int, _code: String, _rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_WARNING:
			errors += 1

	func _log_message(_message: String, _error: bool) -> void:
		pass


var error_counter := ErrorCounter.new()


# 画面のテスト用の、main の代わり(保存・効果音・BGM と、設定を写した回数だけを持つ)。
class StubApp extends RefCounted:
	var save
	var sfx
	var bgm
	var overlay = null
	var applied := 0
	var bridge = BrowserBridge.new()
	var session = null
	var renamed := ""

	# 対戦の画面のテスト用: 通信の代わり(LoopTransport)で部屋を作る。hub を 2 つの StubApp で共有すると、互いにつながる
	var hub := {}

	func set_player_name(text: String) -> bool:
		renamed = text
		return Codec.is_valid_name(text)

	func make_session(is_host: bool):
		session = Session.new(LoopTransport.new(hub), is_host, "HOST" if is_host else "GUEST")
		return session

	func close_session() -> void:
		if session != null:
			session.leave()
			session.transport.peers.clear()
			session = null

	func _init(store, parent: Node) -> void:
		save = store
		sfx = Sfx.new()
		bgm = Bgm.new()
		parent.add_child(sfx)
		parent.add_child(bgm)

	func apply_settings() -> void:
		applied += 1

	func open_settings() -> void:
		pass

	func open_data() -> void:
		pass

	var reviewed := []

	func open_review(seed_text: String, actions: String) -> void:
		reviewed.append([seed_text, actions])

	func free_nodes() -> void:
		sfx.free()
		bgm.free()


# 最初のフレームで始める。_initialize の時点ではツリーが動いておらず、足したノードの _ready が呼ばれない。
func _process(_delta: float) -> bool:
	_run_all()
	return true


func _run_all() -> void:
	# テストは同じ瞬間に続けて押すので、押し間違いの受け止めは切っておく(test_press_guard だけが入れる)
	Kit.press_guard_ms = 0
	OS.add_logger(error_counter)
	var failed := 0
	var total := 0
	for m in get_method_list():
		var name: String = m["name"]
		if not name.begins_with("test_"):
			continue
		total += 1
		var t0 := Time.get_ticks_msec()
		var errors_before := error_counter.errors
		var err: String = call(name)
		# 実行時エラーで途中で止まった関数も "" を返すので、前は PASS と数えていた。テストの間に出たエラーを数えて落とす
		if err == "" and error_counter.errors > errors_before:
			err = "runtime error(s) during the test: %d" % (error_counter.errors - errors_before)
		var ms := Time.get_ticks_msec() - t0
		if err == "":
			print("PASS %s (%d ms)" % [name, ms])
		else:
			failed += 1
			printerr("FAIL ", name, ": ", err)
	print("%d passed, %d failed" % [total - failed, failed])
	quit(1 if failed > 0 or total == 0 else 0)


# ---- 共通の道具 ----

func _texts(v, out: Array) -> void:
	if v is String:
		out.append(v)
	elif v is Array:
		for e in v:
			_texts(e, out)
	elif v is Dictionary:
		for k in v:
			_texts(k, out)
			_texts(v[k], out)


# §9.4 の打ち方 P1・P2。
func _policy(name: String, st) -> String:
	var c: Array = st.counts()
	if st.pot >= 800:
		return "B"
	if name == "P2" and st.pot == 0 and st.lives >= 2 and c[2] >= 2:
		return "S"
	if c[0] >= c[1] and c[0] > 0:
		return "H"
	if c[1] > 0:
		return "L"
	return "S"


# 打ち方でランを最後まで進める。[state, stats]
func _play(policy: String, seed_text: String, mode: String = "run", first_daily: bool = false) -> Array:
	var st = RunState.new(seed_text)
	var stats = RunStats.new(mode, first_daily)
	while st.ended == "":
		var a := _policy(policy, st)
		stats.note_counter(true)
		if a == "B":
			stats.on_bank(st.bank(), st)
		else:
			stats.on_guess(st.guess(a), st)
	return [st, stats]


func _ordered_deck(head: Array = []) -> PackedInt32Array:
	var d := PackedInt32Array(head)
	for i in 52:
		if not i in head:
			d.append(i)
	return d


func _stats_with(fields: Dictionary):
	var s = RunStats.new()
	for k in fields:
		s.set(k, fields[k])
	return s


func _fresh_store(store_path: String = TEST_SAVE):
	for p in [store_path, store_path.get_basename() + ".broken.json"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	return SaveStore.new(store_path)


func _write_raw(store_path: String, text: String) -> void:
	var f := FileAccess.open(store_path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


# ---- Phase 0 ----

# AC-18: strings.gd の全文字と ASCII の印字可能文字を、同梱フォントが持つ。
func test_font_covers_strings_and_ascii() -> String:
	var font: Font = load(FONT_PATH)
	if font == null:
		return "cannot load font: " + FONT_PATH
	var codes := {}
	for c in range(0x20, 0x7F):
		codes[c] = true
	var texts := []
	_texts(load(STRINGS_PATH).get_script_constant_map().values(), texts)
	for t in texts:
		for i in t.length():
			codes[t.unicode_at(i)] = true
	var missing := PackedStringArray()
	for c in codes:
		if not font.has_char(c):
			missing.append("U+%04X" % c)
	return "" if missing.is_empty() else "missing glyphs: " + ", ".join(missing)


# AC-5: §9.2 の固定値 5 行。
func test_rng_fixed_values() -> String:
	for k in Fx.FNV:
		if Rng.fnv1a(k) != Fx.FNV[k]:
			return "FNV-1a(%s) = %d" % [k, Rng.fnv1a(k)]
	var r := Rng.new(1)
	var got := []
	for i in 5:
		got.append(r.next())
	if got != Fx.XORSHIFT_SEED1:
		return "xorshift32 seed 1: " + str(got)
	if Rng.new(0).state != 1:
		return "seed 0 must become 1"
	return ""


# AC-5: §9.3 の固定値 4 行(先頭 10 枚の番号と数字、検査値)と、0〜51 を 1 つずつ含むこと。
func test_deck_fixed_values() -> String:
	for row in Fx.DECKS:
		var d := Deck.shuffled(row[0])
		var ids := []
		var ranks := []
		for i in 10:
			ids.append(d[i])
			ranks.append(Deck.rank(d[i]))
		if ids != row[1]:
			return "%s ids %s" % [row[0], str(ids)]
		if ranks != row[2]:
			return "%s ranks %s" % [row[0], str(ranks)]
		if Deck.checksum(d) != row[3]:
			return "%s checksum %d" % [row[0], Deck.checksum(d)]
		var sorted := Array(d)
		sorted.sort()
		if sorted != range(52):
			return "%s is not a permutation of 0..51" % row[0]
	return ""


func test_card_rank_and_suit() -> String:
	var cases := [[0, 1, 0], [12, 13, 0], [13, 1, 1], [25, 13, 1], [26, 1, 2], [51, 13, 3]]
	for c in cases:
		if Deck.rank(c[0]) != c[1] or Deck.suit(c[0]) != c[2]:
			return "card %d -> rank %d suit %d" % [c[0], Deck.rank(c[0]), Deck.suit(c[0])]
	return ""


# ---- Phase 1: ラン ----

# AC-6: §9.4 の quote の固定値。
func test_quote_fixed_values() -> String:
	for q in Fx.QUOTES:
		var got := RunState.quote_value(q[0], q[1], q[2])
		if got != q[3]:
			return "quote(n=%d, w=%d, streak=%d) = %d, want %d" % [q[0], q[1], q[2], got, q[3]]
	return ""


# AC-7: 通しのラン 5 行が、表の全項目で一致する。
func test_policy_runs() -> String:
	for r in Fx.RUNS:
		var res := _play(r[0], r[1])
		var st = res[0]
		var s = res[1]
		var got := [st.ended, st.score, s.draws, s.hits, s.misses, s.same_hits, s.banks, s.best_streak, st.lives]
		var want: Array = r.slice(2)
		if got != want:
			return "%s %s: got %s want %s" % [r[0], r[1], str(got), str(want)]
	return ""


# AC-8: 操作の列からの復元。
func test_replay() -> String:
	var r1 := RunState.replay("LL1:test:2", "LLLLLH")
	if not r1["ok"] or r1["state"].score != 0 or r1["state"].ended != "gameover":
		return "replay test:2"
	var r2 := RunState.replay("LL1:test:6", "SBSSSHLHHH")
	if not r2["ok"] or r2["state"].score != 5000 or r2["state"].ended != "gameover":
		return "replay test:6"
	var played = _play("P1", "LL1:test:1")[0]
	var r3 := RunState.replay("LL1:test:1", played.actions)
	if not r3["ok"] or r3["state"].score != 2720:
		return "replay of P1 test:1 actions: " + played.actions
	var r4 := RunState.replay("LL1:test:1", "H".repeat(60))
	if r4["ok"]:
		return "60 x H must fail"
	return ""


# AC-9: guess の境界。
func test_guess_boundaries() -> String:
	# 今の札が K: HIGH は当たりが 0 枚で invalid、状態を変えない
	var st = RunState.new("x", _ordered_deck([12, 0]))
	if st.guess("H")["result"] != "invalid" or st.pos != 1 or st.actions != "" or st.quote("H") != 0:
		return "K + HIGH must be invalid"
	# 同じ数字: HIGH は外れ、同じ は当たり
	st = RunState.new("x", _ordered_deck([0, 13]))
	if st.guess("H")["result"] != "miss":
		return "HIGH on same rank must miss"
	st = RunState.new("x", _ordered_deck([0, 13]))
	if st.guess("S")["result"] != "hit":
		return "SAME on same rank must hit"
	# 連続 3・6・9 でライフが戻り、4 のときは増えない
	st = RunState.new("x", _ordered_deck())
	st.lives = 1
	var want_lives := {3: 2, 6: 3, 9: 4, 12: 4}
	for i in range(1, 13):
		var res: Dictionary = st.guess("H")
		if res["result"] != "hit":
			return "ordered deck HIGH #%d not hit" % i
		if want_lives.has(i) and st.lives != want_lives[i]:
			return "after streak %d lives %d" % [i, st.lives]
	# ライフ 1 で外すと gameover、その後は invalid
	st = RunState.new("x", _ordered_deck([0, 13]))
	st.lives = 1
	if st.guess("H")["ended"] != "gameover":
		return "miss with 1 life must end"
	if st.guess("L")["result"] != "invalid" or st.bank()["result"] != "invalid":
		return "actions after gameover must be invalid"
	# 残り札の数の合計と hi + lo + sa が n に等しい
	st = RunState.new("LL1:test:2")
	for a in ["L", "L", "L"]:
		var c: Array = st.counts()
		var total := 0
		for v in st.rank_counts():
			total += v
		if c[0] + c[1] + c[2] != st.remaining() or total != st.remaining():
			return "counts do not add up to n"
		st.guess(a)
	st = RunState.new("LL1:test:2")
	if st.rank_counts()[11] != 3 or st.counts()[2] != 3:
		return "test:2 start: Q column %d sa %d" % [st.rank_counts()[11], st.counts()[2]]
	return ""


# AC-10: bank の境界。
func test_bank_boundaries() -> String:
	var st = RunState.new("x", _ordered_deck())
	if st.bank()["result"] != "invalid":
		return "bank with pot 0 must be invalid"
	st.guess("H")
	st.guess("H")
	if st.streak != 2 or st.pot == 0:
		return "setup failed"
	var pot: int = st.pot
	var res: Dictionary = st.bank()
	if res["result"] != "banked" or res["amount"] != pot or st.score != pot or st.pot != 0 or st.streak != 0:
		return "bank result " + str(res)
	if st.quote("H") != RunState.quote_value(st.remaining(), st.counts()[0], 0):
		return "multiplier after bank must be 1.0"
	return ""


# 完走の加点(FR-9・§9.4): 残り 0 枚で、ポット + 3,000 + ライフ × 1,000。
func test_clear_bonus() -> String:
	var res := _play("P1", "LL1:test:14")
	var st = res[0]
	if st.ended != "clear" or st.pot != 0 or st.remaining() != 0:
		return "test:14 must clear with empty pot"
	return ""


# AC-11: §9.5 の固定値と連続日数。
func test_day_index() -> String:
	for r in Fx.DAY_NOS:
		if DayIndex.day_no(r[0], r[1], r[2]) != r[3]:
			return "day_no %s = %d" % [str(r), DayIndex.day_no(r[0], r[1], r[2])]
	if DayIndex.daily_seed_text(DayIndex.date_string(2026, 11, 11)) != "LL1:daily:2026-11-11":
		return "daily seed text"
	var s := {"last": "2026-11-10", "count": 4}
	if DayIndex.next_streak(s, "2026-11-11") != {"last": "2026-11-11", "count": 5}:
		return "yesterday -> +1"
	if DayIndex.next_streak({"last": "2026-11-11", "count": 4}, "2026-11-11")["count"] != 4:
		return "today -> unchanged"
	if DayIndex.next_streak({"last": "2026-11-09", "count": 4}, "2026-11-11")["count"] != 1:
		return "2 days ago -> 1"
	if DayIndex.next_streak({"last": "2026-12-31", "count": 2}, "2027-01-01")["count"] != 3:
		return "year boundary"
	if DayIndex.next_streak({"last": "", "count": 0}, "2026-11-11")["count"] != 1:
		return "first time -> 1"
	return ""


# ---- Phase 1: 実績・称号・解放 ----

# AC-12: 実績 35 個を、ちょうど満たす値と 1 だけ足りない値で判定する。
# [ID, ラン終了時か, 満たす集計値, 足りない集計値, 満たす ctx, 足りない ctx, 足りない側のラン終了時]
func test_achievement_thresholds() -> String:
	var cleared := {"cleared": true}
	var vs := {"mode": "versus", "versus_done": true}
	var cases := [
		["A-01", true, {}, {}, {}, {}, false],
		["A-02", false, {"banks": 1}, {"banks": 0}],
		["A-03", false, {"best_streak": 3}, {"best_streak": 2}],
		["A-04", false, {"best_streak": 5}, {"best_streak": 4}],
		["A-05", false, {"best_streak": 8}, {"best_streak": 7}],
		["A-06", false, {"best_streak": 12}, {"best_streak": 11}],
		["A-07", false, {"longshot_hits": 1}, {"longshot_hits": 0}],
		["A-08", true, {}, {}, {"totals": {"longshot_hits": 25}}, {"totals": {"longshot_hits": 24}}],
		["A-09", false, {"max_gain": 3000}, {"max_gain": 2999}],
		["A-10", false, {"banks": 5}, {"banks": 4}],
		["A-11", false, {"max_bank": 3000}, {"max_bank": 2999}],
		["A-12", false, {"max_bank": 8000}, {"max_bank": 7999}],
		["A-13", true, cleared, {"cleared": false}],
		["A-14", true, {"cleared": true, "end_lives": 4}, {"cleared": true, "end_lives": 3}],
		["A-15", true, {"cleared": true, "misses": 6}, {"cleared": true, "misses": 7}],
		["A-16", true, {"score": 3000}, {"score": 2999}],
		["A-17", true, {"score": 10000}, {"score": 9999}],
		["A-18", true, {"score": 20000}, {"score": 19999}],
		["A-19", true, {"cleared": true, "counter_shown": false}, {"cleared": true, "counter_shown": true}],
		["A-20", false, {"comeback": true}, {"comeback": false}],
		["A-21", false, {"life_regains": 3}, {"life_regains": 2}],
		["A-22", false, {"same_hits": 1}, {"same_hits": 0}],
		["A-23", true, {"mode": "daily", "first_daily": true}, {"mode": "run"}],
		["A-24", true, {}, {}, {"daily_streak": 7}, {"daily_streak": 6}],
		["A-25", true, {}, {}, {"daily_days": 30}, {"daily_days": 29}],
		["A-26", true, {}, {}, {"totals": {"runs": 50}}, {"totals": {"runs": 49}}],
		["A-27", true, {}, {}, {"totals": {"runs": 200}}, {"totals": {"runs": 199}}],
		["A-28", true, {}, {}, {"totals": {"total_score": 100000}}, {"totals": {"total_score": 99999}}],
		["A-29", true, {}, {}, {"totals": {"total_score": 1000000}}, {"totals": {"total_score": 999999}}],
		["A-30", false, {"sure_misses": 1}, {"sure_misses": 0}],
		["A-31", false, {"max_pot_lost": 5000}, {"max_pot_lost": 4999}],
		["A-32", false, {"same_hits": 2}, {"same_hits": 1}],
		["A-33", true, vs, {"mode": "versus", "versus_done": false}],
		["A-34", true, {"mode": "versus", "versus_done": true, "versus_players": 2, "versus_solo_first": true}, {"mode": "versus", "versus_done": true, "versus_players": 2, "versus_solo_first": false}],
		["A-34", true, {"mode": "versus", "versus_done": true, "versus_players": 2, "versus_solo_first": true}, {"mode": "versus", "versus_done": true, "versus_players": 1, "versus_solo_first": true}],
		["A-35", true, {"mode": "versus", "versus_done": true, "versus_players": 4, "versus_solo_first": true}, {"mode": "versus", "versus_done": true, "versus_players": 3, "versus_solo_first": true}],
		# ラン終了時だけの条件は、1 手ごとの呼び出しでは満たさない
		["A-13", true, cleared, cleared, {}, {}, false],
		["A-16", true, {"score": 3000}, {"score": 3000}, {}, {}, false],
	]
	var seen := {}
	var checked := 0
	for c in cases:
		var ok_ctx: Dictionary = c[4] if c.size() > 4 else {}
		var ng_ctx: Dictionary = c[5] if c.size() > 5 else {}
		var ng_end: bool = c[6] if c.size() > 6 else c[1]
		if not c[0] in Ach.judge(_stats_with(c[2]), ok_ctx, c[1]):
			return "%s should be met with %s %s" % [c[0], str(c[2]), str(ok_ctx)]
		if c[0] in Ach.judge(_stats_with(c[3]), ng_ctx, ng_end):
			return "%s should not be met with %s %s" % [c[0], str(c[3]), str(ng_ctx)]
		seen[c[0]] = true
		checked += 2
	if seen.size() != 35 or checked < 70:
		return "covered %d ids, %d checks" % [seen.size(), checked]
	# 今日の山札の 2 回目からは、どの実績にも数えない(D-9)
	var second = _stats_with({"mode": "daily", "first_daily": false, "banks": 5, "best_streak": 12, "score": 30000})
	if not Ach.judge(second, {"totals": {"runs": 999}}, true).is_empty():
		return "second daily attempt must not count"
	return ""


func test_achievement_ids() -> String:
	var want := []
	for i in range(1, 36):
		want.append("A-%02d" % i)
	if Ach.ids() != want:
		return "ids " + str(Ach.ids())
	if S.ACHIEVEMENTS.keys() != want:
		return "strings.gd ACHIEVEMENTS keys differ"
	for id in want:
		if Ach.is_hidden(id) != (id in ["A-30", "A-31", "A-32"]):
			return "hidden flag " + id
	return ""


# AC-13: 称号と解放。
func test_titles_and_unlocks() -> String:
	var titles := [[0, 1], [4999, 1], [5000, 2], [1999999, 9], [2000000, 10]]
	for t in titles:
		if Progress.title_rank(t[0]) != t[1]:
			return "title_rank(%d) = %d" % [t[0], Progress.title_rank(t[0])]
	if S.TITLES.size() != 10:
		return "10 titles"
	if Progress.to_next_title(0) != 5000 or Progress.to_next_title(4999) != 1 or Progress.to_next_title(5000) != 15000 or Progress.to_next_title(2000000) != -1:
		return "points to the next title"
	var many := {}
	for i in range(1, 24):
		many["A-%02d" % i] = "2026-11-11"
	var many_plus := many.duplicate()
	many_plus["A-24"] = "2026-11-11"
	# [ID, 条件前の実績, 条件前の通算, 条件後の実績, 条件後の通算]
	var cases := [
		["B-01", {}, 0, {}, 0], ["B-02", {}, 0, {}, 0], ["T-01", {}, 0, {}, 0],
		["B-03", {}, 0, {"A-04": "d"}, 0], ["B-04", {}, 0, {"A-13": "d"}, 0],
		["B-05", {}, 19999, {}, 20000], ["B-06", {}, 0, {"A-24": "d"}, 0],
		["B-07", {}, 0, {"A-17": "d"}, 0], ["B-08", many, 0, many_plus, 0],
		["T-02", {}, 4999, {}, 5000], ["T-03", {}, 49999, {}, 50000],
		["T-04", {}, 199999, {}, 200000], ["T-05", {}, 0, {"A-14": "d"}, 0],
	]
	for c in cases:
		var start: bool = Progress.BACKS.get(c[0], Progress.TABLES.get(c[0]))[0] == "start"
		if not start and Progress.is_unlocked(c[0], c[1], c[2]):
			return c[0] + " unlocked too early"
		if not Progress.is_unlocked(c[0], c[3], c[4]):
			return c[0] + " not unlocked"
	if Progress.BACKS.size() != 8 or Progress.TABLES.size() != 5:
		return "8 backs and 5 tables"
	return ""


# ---- Phase 1: 共有テキスト ----

# AC-17: §9.11 の形。日本語の部分は strings.gd の定数から組む(AC-19)。
func test_share_text() -> String:
	if ShareText.group(0) != "0" or ShareText.group(999) != "999" or ShareText.group(1000) != "1,000" or ShareText.group(1234567) != "1,234,567":
		return "group"
	var d1 := ShareText.build("daily", 315, "2026-11-11", 1, 2720, false, 30, 4, "")
	var want1 := "LuckLadder %s No.315 (2026-11-11) %s\n%s" % [S.SHARE_DAILY, S.SHARE_FIRST, S.SHARE_LINE % ["2,720", 30, 4]]
	if d1 != want1:
		return "daily first: " + d1
	var d2 := ShareText.build("daily", 315, "2026-11-11", 2, 2720, false, 30, 4, "")
	if d2.split("\n")[0] != "LuckLadder %s No.315 (2026-11-11) %s" % [S.SHARE_DAILY, S.SHARE_NTH % 2]:
		return "daily second: " + d2
	var r := ShareText.build("run", 315, "2026-11-11", 1, 13225, true, 51, 6, "https://example.github.io/luck-ladder/")
	var want3 := "LuckLadder %s\n%s%s\nhttps://example.github.io/luck-ladder/" % [S.SHARE_RUN, S.SHARE_CLEAR, S.SHARE_LINE % ["13,225", 51, 6]]
	if r != want3:
		return "run clear: " + r
	if not S.SHARE_LINE.begins_with("%s") or not S.SHARE_NTH.begins_with("%d"):
		return "share format strings"
	if not B.SHARE_URL.begins_with("https://") or not B.SHARE_URL.ends_with("/"):
		return "SHARE_URL: " + B.SHARE_URL
	return ""


# ---- Phase 1: 保存 ----

# AC-14: 保存の流れ。
func test_save_store_flow() -> String:
	var store = _fresh_store()
	var s = _play("P1", "LL1:test:1")[1]
	store.save_current("run", "LL1:test:1", "2026-11-11", "LLH", true)
	store.finish_run(s, "2026-11-11", 315)
	store = SaveStore.new(TEST_SAVE)
	if store.data["totals"]["runs"] != 1 or store.data["current_run"] != null:
		return "after one run: " + str(store.data["totals"])
	store.save_current("run", "LLR:1:2", "2026-11-11", "HL", true)
	store.save_current("daily", "LL1:daily:2026-11-11", "2026-11-11", "S", false)
	store = SaveStore.new(TEST_SAVE)
	if store.current("run") == null or store.current("daily") == null:
		return "run and daily in progress at the same time"
	store.drop_stale_daily("2026-11-12")
	if store.current("daily") != null or store.current("run") == null:
		return "stale daily must be dropped"
	for i in range(1, 12):
		store.finish_run(_play("P1", "LL1:test:%d" % i)[1], "2026-11-11", 315)
	var tops: Array = store.data["top_runs"]
	if tops.size() != 10:
		return "top_runs size %d" % tops.size()
	for i in range(1, tops.size()):
		if tops[i - 1]["score"] < tops[i]["score"]:
			return "top_runs not sorted"
	# 今日の山札: 初回と 2 回目
	store = _fresh_store()
	var first = _play("P1", "LL1:daily:2026-11-11", "daily", true)[1]
	store.finish_run(first, "2026-11-11", 315)
	var e: Dictionary = store.data["daily"]["2026-11-11"]
	if e["attempts"] != 1 or e["score"] != first.score or store.data["daily_days"] != 1 or store.data["daily_streak"]["count"] != 1:
		return "first daily: " + str(e)
	var totals_before: Dictionary = store.data["totals"].duplicate()
	var ach_before: Dictionary = store.data["achievements"].duplicate()
	var tops_before: Array = store.data["top_runs"].duplicate(true)
	var second = _play("P2", "LL1:daily:2026-11-11", "daily", false)[1]
	var res: Dictionary = store.finish_run(second, "2026-11-11", 315)
	e = store.data["daily"]["2026-11-11"]
	if e["attempts"] != 2 or e["score"] != first.score or res["attempt"] != 2:
		return "second daily: " + str(e)
	if store.data["totals"] != totals_before or store.data["achievements"] != ach_before or store.data["top_runs"] != tops_before:
		return "second daily changed records"
	if store.data["daily_days"] != 1:
		return "daily_days counted twice"
	return ""


# 結果画面のための戻り値: 新しい実績と称号・解放。
func test_finish_run_result() -> String:
	var store = _fresh_store()
	var res: Dictionary = store.finish_run(_play("P1", "LL1:test:14")[1], "2026-11-11", 315)
	for id in ["A-01", "A-02", "A-13", "A-16", "A-17"]:
		if not id in res["new_achievements"]:
			return "missing %s in %s" % [id, str(res["new_achievements"])]
	if res["title_before"] != 1 or res["title_after"] != 2:
		return "title %d -> %d" % [res["title_before"], res["title_after"]]
	for id in ["B-03", "B-04", "B-07", "T-02"]:
		if not id in res["new_unlocks"]:
			return "missing unlock %s in %s" % [id, str(res["new_unlocks"])]
	var again: Dictionary = store.finish_run(_play("P1", "LL1:test:14")[1], "2026-11-11", 315)
	if "A-13" in again["new_achievements"]:
		return "achievement reported twice"
	var s = _stats_with({"best_streak": 5})
	if store.judge_move(s, "2026-11-12") != []:
		return "judge_move must skip achieved ones"
	return ""


# AC-15: 壊れた値は、その項目だけ既定値に戻る。
func test_save_sanitize() -> String:
	_fresh_store()
	_write_raw(TEST_SAVE, "{broken")
	var store = SaveStore.new(TEST_SAVE)
	if store.data["totals"]["runs"] != 0 or not FileAccess.file_exists(TEST_SAVE.get_basename() + ".broken.json"):
		return "broken json must reset and keep a copy"
	if Codec.sanitize({"version": 2, "totals": {"runs": 5}})["broken"] != true:
		return "version 2 must reset"
	var good: Dictionary = Codec.defaults("Alice")
	good["totals"]["runs"] = 3
	var cases := [
		["settings", "sfx_volume", 99, 7],
		["settings", "bgm_volume", -1, 5],
		["settings", "name", "ABCDEFGHI", null],
		["settings", "name", "AB\nC", null],
		["settings", "name", "", null],
		["settings", "card_back", "B-99", "B-01"],
		["settings", "card_back", "B-03", "B-01"],
		["settings", "table", "B-01", "T-01"],
		["settings", "fx", "max", "full"],
	]
	for c in cases:
		var raw: Dictionary = good.duplicate(true)
		raw[c[0]][c[1]] = c[2]
		var res := Codec.sanitize(raw)
		var got = res["data"][c[0]][c[1]]
		if res["broken"] or res["data"]["totals"]["runs"] != 3:
			return "%s.%s must only reset that field" % [c[0], c[1]]
		if c[3] == null:
			if got == c[2] or not Codec.is_valid_name(got):
				return "name %s accepted" % str(c[2]).c_escape()
		elif got != c[3]:
			return "%s.%s = %s" % [c[0], c[1], str(got)]
	var raw2: Dictionary = good.duplicate(true)
	raw2["current_run"] = {"mode": "run", "seed_text": "LLR:1:2", "date": "2026-11-11", "actions": "HXL", "counter_shown": true}
	raw2["achievements"] = {"A-99": "2026-11-11", "A-01": "2026-11-11", "A-02": 5}
	raw2["top_runs"] = [{"score": -1, "cleared": false, "draws": 3, "date": "2026-11-11", "mode": "run"}, {"score": 10.0, "cleared": true, "draws": 51, "date": "2026-11-11", "mode": "run"}]
	raw2["daily"] = {"bad": {}, "2026-11-11": {"no": 315, "attempts": 1, "score": 5, "cleared": false, "draws": 4, "best_streak": 1}}
	var d: Dictionary = Codec.sanitize(raw2)["data"]
	if d["current_run"] != null:
		return "actions HXL must drop current_run"
	if d["achievements"] != {"A-01": "2026-11-11"}:
		return "achievements " + str(d["achievements"])
	if d["top_runs"].size() != 1 or not d["top_runs"][0]["score"] is int:
		return "top_runs " + str(d["top_runs"])
	if d["daily"].keys() != ["2026-11-11"]:
		return "daily " + str(d["daily"])
	# 解放済みの裏面は残る
	var raw3: Dictionary = good.duplicate(true)
	raw3["achievements"] = {"A-04": "2026-11-11"}
	raw3["settings"]["card_back"] = "B-03"
	if Codec.sanitize(raw3)["data"]["settings"]["card_back"] != "B-03":
		return "unlocked card back must stay"
	# 型の違う値で落ちない
	for junk in [null, 5, "x", [], {"version": "1"}, {"version": 1, "settings": [], "totals": "x", "top_runs": {}, "daily": [], "daily_streak": 3}]:
		Codec.sanitize(junk)
	return ""


# AC-16: 書き出しと読み込み。
func test_export_import() -> String:
	var store = _fresh_store()
	store.finish_run(_play("P1", "LL1:test:14")[1], "2026-11-11", 315)
	store.save_current("run", "LLR:1:2", "2026-11-11", "HL", true)
	var text: String = store.export_text()
	if not text.begins_with("LL1."):
		return "prefix"
	var res := Codec.from_export(text)
	var want: Dictionary = store.data.duplicate(true)
	want["current_run"] = null
	if not res["ok"] or res["data"] != want:
		return "round trip differs"
	var before: Dictionary = store.data.duplicate(true)
	for bad in ["abc", "LL1.###", "", "LL1." + Marshalls.utf8_to_base64("[1,2]"), "LL1." + Marshalls.utf8_to_base64("{\"version\":2}")]:
		if store.import_text(bad):
			return "accepted bad import: " + bad
	if store.data != before:
		return "failed import changed data"
	if not store.import_text("  " + text + "\n") or store.data["current_run"] != null:
		return "good import"
	return ""


# AC-20: 途中のランの保存は 6 つのキーだけで、めくっていない札の番号を持たない。
func test_current_run_keys() -> String:
	var store = _fresh_store()
	var st = RunState.new("LL1:test:1")
	st.guess("L")
	st.guess("L")
	store.save_current("run", st.seed_text, "2026-11-11", st.actions, true, ["A-01"])
	var raw = JSON.parse_string(FileAccess.get_file_as_string(TEST_SAVE))
	var keys: Array = raw["current_run"].keys()
	keys.sort()
	var want := ["actions", "counter_shown", "date", "mode", "run_ach", "seed_text"]
	if keys != want or Codec.RUN_KEYS.size() != 6:
		return "current_run keys " + str(keys)
	# run_ach: 読み戻せる。知らない ID・重なり・型の違う物は落とす。項目の無い古い保存は空になる
	if SaveStore.new(TEST_SAVE).current("run")["run_ach"] != ["A-01"]:
		return "run_ach must survive a reload"
	var rec: Dictionary = raw["current_run"]
	rec["run_ach"] = ["A-01", "A-01", "Z-99", 7]
	if Codec.sanitize_run(rec, "run")["run_ach"] != ["A-01"]:
		return "run_ach must drop junk"
	rec.erase("run_ach")
	if Codec.sanitize_run(rec, "run") == null or Codec.sanitize_run(rec, "run")["run_ach"] != []:
		return "a save without run_ach must load with an empty list"
	var restored := RunState.replay(raw["current_run"]["seed_text"], raw["current_run"]["actions"])
	if not restored["ok"] or restored["state"].pos != st.pos or restored["state"].pot != st.pot:
		return "restore from save"
	return ""


# 押し間違いの受け止め: 画面が出た直後と手の直後は、次の手を受けない。めくりの途中のスワイプは飛ばすだけ。
# 実績の通知は、札がめくれてから出す。
func test_press_guard() -> String:
	Tokens.apply_settings({})
	var app := StubApp.new(_fresh_store(), root)
	var st = RunState.new("x", _ordered_deck())
	var play = PlayScreen.new()
	play.setup(app, st, RunStats.new("run", false), "run", "2026-11-11", false)
	Kit.press_guard_ms = 300
	root.add_child(play)
	play.relayout(true, Rect2(0, 0, 1280, 720))
	var err := ""
	play._act("H", true)
	if st.actions != "":
		err = "a press right after the screen opened must be dropped"
	play.quiet_until = 0
	play.last_input_frame = -1
	play._act("H", true)
	play._skip_flip()
	play.last_input_frame = -1
	play._act("H", true)
	Kit.press_guard_ms = 0
	if err == "" and st.actions != "H":
		err = "a second press right after a move must be dropped, got " + st.actions
	# めくりの途中に札の上を押してはじいても、次の手にならない
	play.quiet_until = 0
	play.last_input_frame = -1
	play._act("H", true)
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = play.card.get_global_rect().get_center()
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.position = down.position - Vector2(0, 200)
	play._input(down)
	play._skip_flip()
	play.last_input_frame = -1
	play._input(up)
	if err == "" and st.actions != "HH":
		err = "a swipe that began during the flip must only skip it, got " + st.actions
	# 3 連続目(A-03): 通知は札がめくれてから
	play.last_input_frame = -1
	play._act("H", true)
	if err == "" and (play.pending_toasts != ["A-03"] or play.toast.busy):
		err = "the toast must wait for the flip: " + str(play.pending_toasts)
	play._skip_flip()
	if err == "" and (not play.pending_toasts.is_empty() or not play.toast.busy):
		err = "the toast must come out after the flip"
	play.free()
	return err


# 手の途中で取った実績は、その手の保存に入る(「つづきから」の後も結果に出すため)。
func test_run_ach_saved_with_the_move() -> String:
	Tokens.apply_settings({})
	var app := StubApp.new(_fresh_store(), root)
	var play = PlayScreen.new()
	play.setup(app, RunState.new("x", _ordered_deck()), RunStats.new("run", false), "run", "2026-11-11", false)
	root.add_child(play)
	play.relayout(true, Rect2(0, 0, 1280, 720))
	for i in 3:
		play.last_input_frame = -1
		play._act("H", true)
		play._skip_flip()
	var rec = app.save.current("run")
	var streak: int = play.stats.best_streak
	play.free()
	if streak != 3 or rec == null or rec["run_ach"] != ["A-03"]:
		return "streak %d, saved %s" % [streak, str(rec)]
	return ""


# AC-28 の一部: 保存先に書けなくてもランを終えられる。
func test_unwritable_store() -> String:
	var store = FailStore.new("user://ll_never_written.json")
	if store.writable:
		return "writable must be false"
	store.save_current("run", "LLR:1:2", "2026-11-11", "H", true)
	var res: Dictionary = store.finish_run(_play("P1", "LL1:test:1")[1], "2026-11-11", 315)
	if store.data["totals"]["runs"] != 1 or not "A-01" in res["new_achievements"]:
		return "records must stay in memory"
	return ""


# Web では localStorage(luck-ladder/ + ファイル名)に読み書きし、user:// には書かない(user:// は同じサイトのゲーム全部で 1 つ)。
# localStorage に無い時だけ、v0.6.0 までの user:// の保存を読んで、すぐ移す。
func test_web_store() -> String:
	var old = _fresh_store()
	old.data["totals"]["runs"] = 7
	old.write()
	var file_text := FileAccess.get_file_as_string(TEST_SAVE)
	var s := WebStore.new(TEST_SAVE)
	s.web = true
	s.load_file()
	var key := "luck-ladder/ll_test_save"
	if s.data["totals"]["runs"] != 7 or not s.box.has(key) or JSON.parse_string(s.box[key])["totals"]["runs"] != 7:
		return "the old user:// save must move to the storage: " + str(s.box.keys())
	s.save_current("run", "LLR:1:2", "2026-11-11", "H", true)
	s.data["totals"]["runs"] = 9
	s.write()
	if FileAccess.get_file_as_string(TEST_SAVE) != file_text:
		return "must not write user://"
	s.load_file()
	if s.data["totals"]["runs"] != 9 or s.current("run") == null:
		return "the storage must win over the old file"
	# 壊れていたら、写しを別のキーに置いて既定値で始める(E-7)
	s.box[key] = "{broken"
	s.load_file()
	if s.box.get(key + ".broken") != "{broken" or s.data["totals"]["runs"] != 0 or JSON.parse_string(s.box[key]) == null:
		return "broken storage: " + str(s.box)
	if FileAccess.get_file_as_string(TEST_SAVE) != file_text or FileAccess.file_exists(TEST_SAVE.get_basename() + ".broken.json"):
		return "must not write user:// for a broken save"
	# どこにも無ければ、既定値を localStorage にだけ置く
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SAVE))
	s.box.clear()
	s.load_file()
	if s.box.keys() != [key] or FileAccess.file_exists(TEST_SAVE):
		return "a fresh start must write only the storage: " + str(s.box.keys())
	return ""


# 保存の文字は、どの項目も上限いっぱいでも小さい(localStorage は同じサイトのゲームで共有。およそ 500 万文字)。
func test_save_size_bound() -> String:
	var d: Dictionary = Codec.defaults("WWWWWWWW")
	for k in d["totals"]:
		d["totals"][k] = B.SAVE_INT_MAX
	for k in d["casino"]:
		d["casino"][k] = B.SAVE_INT_MAX
	for id in Ach.DEFS:
		d["achievements"][id] = "2026-11-11"
	for i in B.TOP_RUNS:
		d["top_runs"].append({"score": B.SAVE_INT_MAX, "cleared": false, "draws": 51, "date": "2026-11-11", "mode": "versus"})
	for m in range(1, 13):
		for day in range(1, 6):
			d["daily"]["2026-%02d-%02d" % [m, day]] = {"no": -B.SAVE_INT_MAX, "attempts": B.SAVE_INT_MAX, "score": B.SAVE_INT_MAX, "cleared": false, "draws": 51, "best_streak": 51}
	d["daily_days"] = B.SAVE_INT_MAX
	d["daily_streak"] = {"last": "2026-11-11", "count": B.SAVE_INT_MAX}
	for mode in ["run", "daily"]:
		d["current_" + mode] = {"mode": mode, "seed_text": "W".repeat(Codec.SEED_TEXT_MAX), "date": "2026-11-11",
			"actions": "H".repeat(B.ACTIONS_MAX), "counter_shown": true, "run_ach": Ach.DEFS.keys()}
	if d["daily"].size() != B.DAILY_KEEP:
		return "daily entries %d" % d["daily"].size()
	var n := JSON.stringify(d, "\t").length()
	print("    largest save: %d chars" % n)
	return "" if n <= 20000 else "largest save %d chars" % n


# ---- Phase 2 ----

# AC-22 の一部: FR-4 の要素がすべて画面の中にあり、重ならない。ボタンの大きさ(§9.1・INV-11)。
func test_play_layout() -> String:
	var need := ["pause", "score", "lives", "ladder", "deck", "deck_label", "card", "pot", "counter", "high", "same", "bank", "low"]
	for landscape in [true, false]:
		var r: Dictionary = PlayLayout.rects(landscape)
		var screen := Rect2(Vector2.ZERO, PlayLayout.size(landscape))
		var tag := "landscape" if landscape else "portrait"
		for k in need:
			if not r.has(k):
				return "%s: missing %s" % [tag, k]
		var keys: Array = r.keys()
		for i in keys.size():
			if not screen.encloses(r[keys[i]]):
				return "%s: %s is outside the screen" % [tag, keys[i]]
			for j in range(i + 1, keys.size()):
				if r[keys[i]].intersects(r[keys[j]]):
					return "%s: %s overlaps %s" % [tag, keys[i], keys[j]]
		for k in ["high", "low", "same", "bank"]:
			if r[k].size.x < 96 or r[k].size.y < 96:
				return "%s: %s smaller than 96x96" % [tag, k]
		var hl := Vector2(280, 120) if landscape else Vector2(660, 110)
		var sb := Vector2(136, 120) if landscape else Vector2(320, 110)
		for k in ["high", "low"]:
			if r[k].size.x < hl.x or r[k].size.y < hl.y:
				return "%s: %s size %s" % [tag, k, str(r[k].size)]
		for k in ["same", "bank"]:
			if r[k].size.x < sb.x or r[k].size.y < sb.y:
				return "%s: %s size %s" % [tag, k, str(r[k].size)]
		if not (r["high"].position.y < r["same"].position.y and r["same"].position.y < r["low"].position.y and r["same"].position.x < r["bank"].position.x):
			return "%s: order must be HIGH / SAME BANK / LOW" % tag
		if not landscape:
			for k in ["high", "low", "same", "bank"]:
				if r[k].position.y < 768:
					return "portrait: %s above y 768" % k
		# 重ねて出す物(手ほどき・呼びかけ・一時停止の当たり)も画面の中に収まる
		var o: Dictionary = PlayLayout.over(landscape)
		for k in ["pause_hit", "callout", "tut1", "tut2", "tut3", "toast"]:
			if not o.has(k) or not screen.encloses(o[k]):
				return "%s: over %s missing or outside" % [tag, k]
		if o["pause_hit"].size.x < 96 or o["pause_hit"].size.y < 96 or not o["pause_hit"].encloses(r["pause"]):
			return "%s: pause hit area" % tag
		# 手ほどきが、残り札の表示とその見出しを隠さない
		for k in ["tut1", "tut2", "tut3"]:
			if o[k].intersects(r["counter"]) or o[k].intersects(r["counter_label"]):
				return "%s: %s covers the counter" % [tag, k]
	return ""


# ---- Phase 3 ----

# INV-6: Playfair Display は ASCII の印字可能文字と × を持つ(直立とイタリックの両方)。
func test_number_font_coverage() -> String:
	for path in ["res://assets/fonts/PlayfairDisplay-Variable.ttf", "res://assets/fonts/PlayfairDisplay-Italic-Variable.ttf"]:
		var font: Font = load(path)
		if font == null:
			return "cannot load " + path
		var codes := range(0x20, 0x7F)
		codes.append(0xD7)
		for c in codes:
			if not font.has_char(c):
				return "%s lacks U+%04X" % [path, c]
	return ""


# AC-29: 音量の段 → dB。段 0 で無音、段 1 で -27、段 10 で 0。
func test_volume_steps() -> String:
	if Sfx.step_to_db(0) > -79.0:
		return "step 0 must be silent"
	if Sfx.step_to_db(1) != -27.0 or Sfx.step_to_db(10) != 0.0 or Sfx.step_to_db(5) != -15.0:
		return "step table: %s %s %s" % [Sfx.step_to_db(1), Sfx.step_to_db(5), Sfx.step_to_db(10)]
	return ""


# §9.13: 効果音 12 種は 44.1 kHz・モノラル・16 ビットで 1.5 秒以下(clear だけ 3 秒以下)。BGM 3 曲は 1 曲 600 KB 以下。
func test_audio_assets() -> String:
	if Sfx.NAMES.size() != 12:
		return "12 sfx names"
	for n in Sfx.NAMES:
		var bytes := FileAccess.get_file_as_bytes("res://assets/sfx/%s.wav" % n)
		if bytes.size() < 44:
			return "missing sfx " + n
		var channels := bytes.decode_u16(22)
		var rate := bytes.decode_u32(24)
		var bits := bytes.decode_u16(34)
		var sec := float(bytes.decode_u32(40)) / (rate * channels * bits / 8)
		if channels != 1 or rate != 44100 or bits != 16 or sec > (3.0 if n == "clear" else 1.5):
			return "%s: ch %d rate %d bits %d sec %s" % [n, channels, rate, bits, sec]
	for n in Bgm.NAMES:
		var size := FileAccess.get_file_as_bytes("res://assets/bgm/%s.ogg" % n).size()
		if size == 0 or size > 600 * 1024:
			return "%s: %d bytes" % [n, size]
	return ""


# AC-28・E-16・E-36: 知らない名前の音を鳴らしても落ちない。音量 0 では鳴らさない。
func test_audio_missing_is_silent() -> String:
	var sfx = Sfx.new()
	root.add_child(sfx)
	sfx.play("no_such_sound")
	sfx.set_volume(0)
	sfx.play("tap")
	var bgm = Bgm.new()
	root.add_child(bgm)
	bgm.play("no_such_track")
	bgm.unlock()
	bgm.set_volume(0)
	bgm.set_paused(true)
	sfx.queue_free()
	bgm.queue_free()
	return ""


# 設定の写し: 速さ「速い」は 0.6 倍、演出「控えめ」は lite。
func test_tokens_settings() -> String:
	Tokens.apply_settings({"speed": "fast", "fx": "lite"})
	if not is_equal_approx(Tokens.t(1.0), 0.6) or not Tokens.lite:
		return "fast + lite"
	Tokens.apply_settings({"speed": "normal", "fx": "full"})
	if Tokens.t(1.0) != 1.0 or Tokens.lite:
		return "normal + full"
	# INV-13: 当たり外れが分かるまで(滑り + めくり)が 0.5 秒以内
	if Tokens.DEAL + Tokens.FLIP > 0.5:
		return "reveal takes longer than 0.5 s"
	return ""


# FR-16: 途中のランを、状態と集計値ごと復元する。
func test_rebuild_with_stats() -> String:
	var played := _play("P1", "LL1:test:14")
	var st = played[0]
	var s = played[1]
	var r := RunStats.rebuild("LL1:test:14", st.actions, "run", false, true)
	if not r["ok"]:
		return "rebuild failed"
	var a = r["stats"]
	for k in ["draws", "hits", "misses", "banks", "best_streak", "max_gain", "max_bank", "longshot_hits", "score", "cleared", "end_lives"]:
		if a.get(k) != s.get(k):
			return "%s: %s vs %s" % [k, str(a.get(k)), str(s.get(k))]
	if RunStats.rebuild("LL1:test:14", "BHL", "run", false, true)["ok"]:
		return "bank with empty pot must fail"
	var part := RunStats.rebuild("LL1:test:14", st.actions.substr(0, 10), "run", false, true)
	if not part["ok"] or part["state"].actions != st.actions.substr(0, 10):
		return "partial rebuild"
	return ""


# 画面を実際に組み立てて動かす。演出は Tween を手で最後まで進める(FR-11 の飛ばしと同じ道)。
# [最後の 1 手の前までの操作, 最後の 1 手, 終わり方] を、横長と縦長、標準と控えめで通す。
func test_play_screen_runs_to_the_end() -> String:
	var clear_actions: String = _play("P1", "LL1:test:14")[0].actions
	var cases := [
		["LL1:test:14", clear_actions.left(-1), clear_actions.right(1), "clear"],
		["LL1:test:2", "LLLLL", "H", "gameover"],
	]
	for lite in [false, true]:
		Tokens.apply_settings({"speed": "normal", "fx": "lite" if lite else "full"})
		for c in cases:
			for landscape in [true, false]:
				var app := StubApp.new(_fresh_store(), root)
				var r := RunStats.rebuild(c[0], c[1], "run", false, true)
				var play = PlayScreen.new()
				play.setup(app, r["state"], r["stats"], "run", "2026-11-11", false)
				var got := []
				play.finished.connect(func(info: Dictionary): got.append(info))
				root.add_child(play)
				play.relayout(landscape, Rect2(Vector2.ZERO, PlayLayout.size(landscape)))
				play._act(c[2], true)
				if not play.busy:
					return "%s: flip did not start" % c[3]
				play._skip_flip()
				if play.busy:
					return "%s: flip did not finish" % c[3]
				play._finish_post()
				var err := ""
				if got.size() != 1 or got[0]["state"].ended != c[3]:
					err = "%s (lite %s, landscape %s): finished %d times" % [c[3], lite, landscape, got.size()]
				elif not "A-01" in got[0]["new_achievements"]:
					err = "%s: A-01 missing in %s" % [c[3], str(got[0]["new_achievements"])]
				elif app.save.data["totals"]["runs"] != 1 or app.save.current("run") != null:
					err = "%s: run not recorded" % c[3]
				if err == "":
					# 結果画面も、同じ結果で両方の配置に組めること
					var res = ResultScreen.new()
					res.setup(app, got[0], 0)
					root.add_child(res)
					for l2 in [true, false]:
						res.relayout(l2, Rect2(Vector2.ZERO, PlayLayout.size(l2)))
					res.free()
				play.free()
				app.free_nodes()
				if err != "":
					return err
	Tokens.apply_settings({})
	return ""


# 確保・無効な手・演出中の連打(E-3・E-5)と、手ほどきの進み方(FR-12)。
func test_play_screen_moves() -> String:
	Tokens.apply_settings({})
	var app := StubApp.new(_fresh_store(), root)
	var st = RunState.new("x", _ordered_deck())
	var play = PlayScreen.new()
	play.setup(app, st, RunStats.new("run", false), "run", "2026-11-11", true)
	root.add_child(play)
	play.relayout(true, Rect2(0, 0, 1280, 720))
	var err := ""
	if play.tut_step != 1 or not play.tut.visible:
		err = "tutorial 1 must show at the start"
	play._act("B", true)
	if err == "" and (st.actions != "" or play.busy):
		err = "bank with empty pot must do nothing"
	# 同じフレームの 2 つ目は捨てる(E-4)
	play._act("H", true)
	if err == "" and st.actions != "":
		err = "second input in the same frame must be dropped"
	# フレームを進められないので、印を戻して次の手として打つ
	play.last_input_frame = -1
	play._act("H", true)
	play.last_input_frame = -1
	play._act("H", true)
	if err == "" and (st.actions != "H" or play.busy):
		err = "second press during the flip must only skip it: actions %s busy %s" % [st.actions, play.busy]
	if err == "" and play.tut_step != 2:
		err = "tutorial 2 after the first move"
	play.last_input_frame = -1
	play._act("H", true)
	play._skip_flip()
	if err == "" and play.tut_step != 3:
		err = "tutorial 3 once the pot is positive, got %d" % play.tut_step
	play.last_input_frame = -1
	play._act("B", true)
	play._finish_post()
	if err == "" and (st.actions != "HHB" or st.score == 0 or play.shown["score"] != float(st.score) or play.shown["pot"] != 0.0):
		err = "bank: actions %s score %d shown %s" % [st.actions, st.score, str(play.shown)]
	if err == "" and (play.tut_step != -1 or not app.save.data["tutorial_done"]):
		err = "tutorial must be done after 3 tips"
	if err == "" and app.save.current("run")["actions"] != "HHB":
		err = "progress must be saved after each move"
	# 一時停止・設定・タイトルも、両方の配置に組めること
	play.last_input_frame = -1
	play._toggle_pause()
	if err == "" and play.pause_layer == null:
		err = "pause did not open"
	play.relayout(false, Rect2(0, -100, 720, 1480))
	play._act("H", true)
	if err == "" and st.actions != "HHB":
		err = "moves must be ignored while paused"
	play.free()
	var settings = SettingsScreen.new()
	settings.setup(app)
	root.add_child(settings)
	var title = TitleScreen.new()
	title.setup({"has_continue": true, "daily_no": 315, "daily_first": 2720, "ach_done": 3, "ach_total": 35, "title_rank": 2})
	root.add_child(title)
	for l in [true, false]:
		settings.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
		title.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
	if err == "" and title.versus.disabled:
		err = "versus must be open"
	# 横長は 2 列: ボタンの列は題名の列より右で、段は 82 以上、称号の行の上で終わる(「つづきから」がある 6 段でも)
	title.relayout(true, Rect2(0, 0, 1280, 720))
	var menu_h: float = title.menu.get_combined_minimum_size().y
	if err == "" and (title.menu.position.x < title.logo.position.x + title.logo.size.x or title.menu.position.y < 0 or title.menu.position.y + menu_h > 668):
		err = "landscape title: the menu must sit right of the logo and above the rank line (%s, h %d)" % [str(title.menu.position), menu_h]
	for b in title.menu.find_children("*", "Button", true, false):
		if err == "" and b.custom_minimum_size.y < 82:
			err = "landscape title buttons must be 82 high: " + b.text
	# 追補 1 §7.1: ブラックジャックとポーカーのボタンは押せて、main が知っている画面へ行く
	var pages := []
	title.page_pressed.connect(func(p: String): pages.append(p))
	for b in title.menu.find_children("*", "Button", true, false):
		if b.text in [S.BTN_BJ, S.BTN_POKER] and not b.disabled:
			b.pressed.emit()
	if err == "" and (pages != ["blackjack", "poker"] or not Main.PAGES.has_all(pages)):
		err = "title must open blackjack and poker: " + str(pages)
	settings._store("fx", "lite")
	if err == "" and (app.save.data["settings"]["fx"] != "lite" or app.applied != 1):
		err = "settings must save and apply at once"
	settings.free()
	title.free()
	app.free_nodes()
	Tokens.apply_settings({})
	return err


# ---- Phase 4 ----

# FR-20: 選べるのは解放済みの物だけ。種類の違う ID・知らない ID は選べない。
func test_collection_select() -> String:
	var store = _fresh_store()
	if store.select("card_back", "B-03") or store.select("table", "T-02") or store.select("card_back", "T-01") or store.select("table", "B-01") or store.select("card_back", "B-99") or store.select("name", "B-01"):
		return "locked or wrong items must not be selectable"
	if not store.select("card_back", "B-02") or store.data["settings"]["card_back"] != "B-02":
		return "B-02 is unlocked from the start"
	store.finish_run(_play("P1", "LL1:test:14")[1], "2026-11-11", 315)
	if not store.select("card_back", "B-04") or not store.select("table", "T-02"):
		return "B-04 (A-13) and T-02 (title 2) must unlock after a clear run"
	store = SaveStore.new(TEST_SAVE)
	if store.data["settings"]["card_back"] != "B-04" or store.data["settings"]["table"] != "T-02":
		return "selection must persist"
	return ""


# テーブルの着せ替え: 色が差し替わり、T-01 に戻すと元の値に戻る。裏面とテーブルの定義が core と合っている。
func test_table_palettes() -> String:
	Tokens.apply_settings({"table": "T-02", "card_back": "B-07"})
	if Tokens.BG_DEEP != Color("#1E0F14") or Tokens.BRASS != Color("#D9B36A") or Tokens.card_back != "B-07":
		return "T-02 not applied"
	Tokens.apply_settings({"table": "T-99", "card_back": "B-99"})
	if Tokens.table != "T-01" or Tokens.card_back != "B-01":
		return "unknown ids must fall back"
	if Tokens.BG_DEEP != Color("#0E1F1C") or Tokens.BRASS_HI != Color("#F0D28A") or Tokens.BET_TOP != Color("#27594E"):
		return "T-01 must restore the exact colors"
	if Tokens.TABLES.keys() != Progress.TABLES.keys() or Tokens.BACKS.keys() != Progress.BACKS.keys():
		return "ids differ between tokens and progress"
	if S.TABLES.keys() != Progress.TABLES.keys() or S.CARD_BACKS.keys() != Progress.BACKS.keys():
		return "ids differ between strings and progress"
	return ""


# 追補 2 AC-B3: 挑戦状のコードは行って戻る。書き換え・形の崩れ・終わっていないラン・通らない名前は落ちる。
func test_challenge_codec() -> String:
	var seed_text := "LLR:1700000000:123456"
	var all: String = _play("P1", seed_text)[0].actions
	var who := String.chr(0x305F) + String.chr(0x308D) + String.chr(0x3046)
	var code := ChallengeCodec.encode(seed_text, all, who)
	var d: Dictionary = ChallengeCodec.decode(code)
	if d["error"] != "" or d["seed_text"] != seed_text or d["actions"] != all or d["name"] != who:
		return "round trip: " + str(d)
	if d["state"].score != RunState.replay(seed_text, all)["state"].score:
		return "the score must come from the replay"
	# 1 文字の書き換え(検査値で落ちる)、長すぎる、空
	var flipped := code.substr(0, 10) + ("A" if code[10] != "A" else "B") + code.substr(11)
	for bad in [flipped, code + "x".repeat(400), ""]:
		if ChallengeCodec.decode(bad)["error"] == "":
			return "a broken code must be refused"
	# 形は合うが中身が通らない物を、検査値つきで作って落ちることを見る
	var raw := func(ver: int, s: String, a: String, n: PackedByteArray) -> String:
		var b := PackedByteArray([ver, s.length()])
		b.append_array(s.to_ascii_buffer())
		b.append(a.length())
		b.append_array(a.to_ascii_buffer())
		b.append(n.size())
		b.append_array(n)
		return Invite.pack(b)
	if ChallengeCodec.decode(raw.call(1, seed_text, all, who.to_utf8_buffer()))["error"] != "":
		return "the hand-made code must match encode"
	if ChallengeCodec.decode(raw.call(2, seed_text, all, who.to_utf8_buffer()))["error"] != "version":
		return "another version must be told apart"
	var cases := [
		["LL1:test:1", all, who.to_utf8_buffer(), "seed of another mode"],
		[seed_text, all.left(3), who.to_utf8_buffer(), "a run that has not ended"],
		[seed_text, all + "H", who.to_utf8_buffer(), "a move after the end"],
		[seed_text, all.replace("H", "X"), who.to_utf8_buffer(), "unknown move"],
		[seed_text, all, "a\nb".to_utf8_buffer(), "control character in the name"],
		[seed_text, all, "123456789".to_utf8_buffer(), "a name longer than 8"],
		[seed_text, all, PackedByteArray([0xE3, 0x81]), "broken UTF-8"],
	]
	for c in cases:
		if ChallengeCodec.decode(raw.call(1, c[0], c[1], c[2]))["error"] == "":
			return "must refuse: " + c[3]
	if ChallengeCodec.encode("LL1:test:1", all, who) != "" or ChallengeCodec.encode(seed_text, all, "") != "":
		return "encode must refuse what decode refuses"
	return ""


# 追補 2 FR-C4: 挑戦状の画面は、読めた物には名前と得点と「はじめる」を、読めない物には断りと「タイトルへ」だけを出す。
func test_challenge_screen() -> String:
	Tokens.apply_settings({})
	var app := StubApp.new(_fresh_store(), root)
	var seed_text := "LLR:1700000000:123456"
	var all: String = _play("P1", seed_text)[0].actions
	var good: Dictionary = ChallengeCodec.decode(ChallengeCodec.encode(seed_text, all, "abc"))
	var err := ""
	for d in [good, ChallengeCodec.decode("broken")]:
		var c = ChallengeScreen.new()
		c.setup(app, d)
		root.add_child(c)
		for l in [true, false]:
			c.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
		var texts: Array = c.box.find_children("*", "Label", true, false).map(func(x): return x.text)
		var names: Array = c.box.find_children("*", "Button", true, false).map(func(x): return x.text)
		var ok: bool = d["error"] == ""
		if err == "" and ok and (not S.CHALLENGE_VS % ["abc", ShareText.group(d["state"].score)] in texts or names != [S.BTN_START, S.BTN_TO_TITLE]):
			err = "a readable challenge shows the name, the score and start"
		if err == "" and not ok and (not S.CHALLENGE_BAD in texts or names != [S.BTN_TO_TITLE]):
			err = "an unreadable challenge only offers the title"
		c.free()
	app.free_nodes()
	return err


# 追補 2 AC-B4・AC-B5・FR-C1: 挑戦状の回は保存データを変えず、結果に相手の点と勝ち負けが出る。「ひとりで遊ぶ」の結果からは挑戦状を作れる。
func test_challenge_play() -> String:
	Tokens.apply_settings({})
	var app := StubApp.new(_fresh_store(), root)
	var seed_text := "LLR:1700000000:123456"
	var all: String = _play("P1", seed_text)[0].actions
	var before := JSON.stringify(app.save.data)
	var r := RunStats.rebuild(seed_text, all.left(-1), "challenge", false, true)
	var play = PlayScreen.new()
	play.setup(app, r["state"], r["stats"], "challenge", "2026-11-16", false)
	var got := []
	play.finished.connect(func(info: Dictionary): got.append(info))
	root.add_child(play)
	play.relayout(true, Rect2(0, 0, 1280, 720))
	play._act(all.right(1), true)
	play._skip_flip()
	play._finish_post()
	var err := ""
	if got.size() != 1:
		err = "the challenge run must finish"
	elif JSON.stringify(app.save.data) != before:
		err = "a challenge run must not change the save data"
	if err == "":
		var info: Dictionary = got[0]
		info["rival"] = {"name": "x", "score": info["state"].score + 1}
		var res = ResultScreen.new()
		res.setup(app, info, 0)
		root.add_child(res)
		res.relayout(false, Rect2(0, 0, 720, 1280))
		var texts: Array = res.box.find_children("*", "Label", true, false).map(func(l): return l.text)
		if not S.CHALLENGE_RIVAL % ShareText.group(info["state"].score + 1) in texts or not S.CHALLENGE_OUTCOMES["lose"] in texts:
			err = "the result must show the rival score and the outcome"
		elif res.challenge_button != null or not res.share_box.text.contains(S.SHARE_CHALLENGE_RESULT):
			err = "a challenge result shares its own text and makes no new challenge"
		res.free()
	play.free()
	# 「ひとりで遊ぶ」の結果: 挑戦状をコピーすると、共有の欄が挑戦状の文になり、中の URL は読める
	if err == "":
		var st = RunState.replay(seed_text, all)["state"]
		var stats = RunStats.rebuild(seed_text, all, "run", false, true)["stats"]
		var res = ResultScreen.new()
		res.setup(app, {"state": st, "stats": stats, "date": "2026-11-16", "mode": "run", "result": {"attempt": 1, "new_unlocks": [], "title_before": 0, "title_after": 0}, "new_achievements": []}, 0)
		root.add_child(res)
		res.relayout(true, Rect2(0, 0, 1280, 720))
		res.challenge_button.pressed.emit()
		var m := RegEx.create_from_string("\\?c=([A-Za-z0-9_-]+)").search(res.share_box.text)
		if not res.share_box.text.begins_with(S.SHARE_HEAD + " " + S.SHARE_CHALLENGE) or m == null or ChallengeCodec.decode(m.get_string(1))["actions"] != all:
			err = "the run result must copy a readable challenge: " + res.share_box.text
		res.free()
	app.free_nodes()
	return err


# FR-14・D-9: 今日の山札をプレイ画面で 2 回終える。1 回目だけが記録に数えられ、2 回目の結果画面は初回を並べて出す。
func test_daily_through_play_screen() -> String:
	Tokens.apply_settings({})
	var app := StubApp.new(_fresh_store(), root)
	var date := "2026-11-11"
	var seed_text := DayIndex.daily_seed_text(date)
	var all: String = _play("P1", seed_text)[0].actions
	var err := ""
	for attempt in [1, 2]:
		var first: bool = app.save.is_first_daily(date)
		if first != (attempt == 1):
			err = "attempt %d: first_daily %s" % [attempt, first]
		var r := RunStats.rebuild(seed_text, all.left(-1), "daily", first, true)
		var play = PlayScreen.new()
		play.setup(app, r["state"], r["stats"], "daily", date, false)
		var got := []
		play.finished.connect(func(info: Dictionary): got.append(info))
		root.add_child(play)
		play.relayout(true, Rect2(0, 0, 1280, 720))
		if err == "" and not play.mode_label.text.contains("315"):
			err = "mode label must show the daily number: " + play.mode_label.text
		play._act(all.right(1), true)
		play._skip_flip()
		play._finish_post()
		if err == "" and (got.size() != 1 or got[0]["result"]["attempt"] != attempt):
			err = "attempt %d did not finish as expected" % attempt
		if err == "":
			var res = ResultScreen.new()
			res.setup(app, got[0], 0)
			root.add_child(res)
			res.relayout(false, Rect2(0, 0, 720, 1280))
			# 「結果をコピー」は、スクロールする中身ではなく下の固定の段にある(中身が長い回に隠れないように)
			if res.buttons.size() != 3 or res.buttons[2].text != S.BTN_COPY_RESULT or res.buttons[2].get_parent() != res.btn_box:
				err = "the copy button must sit in the fixed row"
			# 追補 2 FR-R2: 振り返りのボタンは、そのランの種と操作の列で振り返りを開く
			res.review_button.pressed.emit()
			var st_done = got[0]["state"]
			if err == "" and (not res.box.is_ancestor_of(res.review_button) or app.reviewed.back() != [st_done.seed_text, st_done.actions]):
				err = "the review button must open the review of this run"
			res.free()
		play.free()
	var d: Dictionary = app.save.data
	if err == "" and (d["totals"]["runs"] != 1 or d["daily"][date]["attempts"] != 2 or d["top_runs"].size() != 1 or d["current_daily"] != null):
		err = "only the first attempt counts: runs %d attempts %d" % [d["totals"]["runs"], d["daily"][date]["attempts"]]
	if err == "" and not "A-23" in d["achievements"]:
		err = "A-23 after the first daily"
	app.free_nodes()
	return err


# 追補 2 AC-B1・AC-B2: 振り返りの中身は、途中までを流し直した状態と 1 手ずつ合う。終わった後の手と、知らない操作は受けない。
func test_review() -> String:
	var seed_text := "LL1:test:14"
	var actions: String = _play("P1", seed_text)[0].actions
	var h: Dictionary = RunState.history(seed_text, actions)
	if not h["ok"] or h["steps"].size() != actions.length():
		return "history must have one step per action"
	var worst := 0
	for k in actions.length():
		var s: Dictionary = h["steps"][k]
		var st = RunState.replay(seed_text, actions.left(k + 1))["state"]
		if s["kind"] != ("bank" if actions[k] == "B" else "guess"):
			return "step %d kind" % (k + 1)
		if s["kind"] == "guess":
			worst = maxi(worst, s["pot_lost"])
			if s["pot_after"] != st.pot or s["lives_after"] != st.lives or s["card"] != st.current_card():
				return "step %d does not match the replay" % (k + 1)
	if RunState.history(seed_text, "X")["ok"] or RunState.history(seed_text, actions + "H")["ok"]:
		return "unknown actions and moves after the end must be refused"
	# 画面: 手の数だけ行があり、ポットを失っていれば、その上に 1 行
	Tokens.apply_settings({})
	var app := StubApp.new(_fresh_store(), root)
	var page = ReviewScreen.new()
	page.setup(app)
	page.set_run(seed_text, actions)
	root.add_child(page)
	var err := ""
	for l in [true, false]:
		page.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
		if err == "" and page.body.get_child_count() != actions.length() + (1 if worst > 0 else 0):
			err = "review rows: %d for %d actions" % [page.body.get_child_count(), actions.length()]
	if err == "" and worst > 0 and not page.body.get_child(0).text.contains(ShareText.group(worst)):
		err = "the worst lost pot line: " + page.body.get_child(0).text
	page.free()
	app.free_nodes()
	return err


# FR-18〜FR-20・FR-25・FR-26: 一覧の画面と保存データの画面が、空の記録でも遊んだ後でも、両方の配置に組める。
func test_pages_build() -> String:
	Tokens.apply_settings({})
	var app := StubApp.new(_fresh_store(), root)
	var err := ""
	for played in [false, true]:
		if played:
			app.save.finish_run(_play("P1", "LL1:test:14")[1], "2026-11-11", 315)
		for script in [AchievementsScreen, RecordsScreen, CollectionScreen, SaveDataScreen, HowtoScreen]:
			var page = script.new()
			page.setup(app)
			root.add_child(page)
			for l in [true, false]:
				page.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
			# 遊び方: 見出し 5 つ、ルールと完走の行、操作の行、対戦の 2 行、ブラックジャックとポーカーの行。
			# 完走の行には balance.gd の点が、ディーラーの行には止まる合計が出る
			var want_lines: int = 6 + S.HOWTO_RULES.size() + 1 + S.HOWTO_OPS.size() + 2 + S.HOWTO_BJ.size() + 2 + S.HOWTO_TRIPEAKS.size()
			if script == HowtoScreen and err == "" and (page.body.get_child_count() != want_lines or not page.body.get_child(1 + S.HOWTO_RULES.size()).text.contains("3,000")):
				err = "the how-to page must list the rules, the clear bonus, the controls, versus and the casino"
			if script == HowtoScreen and err == "":
				var all_text := ""
				for c in page.body.get_children():
					all_text += c.text + "\n"
				if "%" in all_text or not all_text.contains(str(B.BJ_DEALER_STAND)):
					err = "the how-to page left a placeholder or lost the dealer's stand total"
			if script == AchievementsScreen and err == "" and page.side.text != S.ACH_COUNT % [app.save.data["achievements"].size(), 35]:
				err = "achievement count: " + page.side.text
			# 通算の表・見出し・「まだ記録がありません」の 3 つと、追補 1 の見出しと表が 3 組
			# 通算・上位の見出しと空の行・持ち点・ブラックジャック・ポーカー・トライピークス(見出しと表で 2 つずつ)
			if script == RecordsScreen and err == "" and not played and page.body.get_child_count() != 11:
				err = "empty records must show the empty line and the wallet and game sections"
			if script == SaveDataScreen and err == "":
				page.import_box.text = "abc"
				page._check_import()
				# 結果は「読み込む」のすぐ下の行に出す(いちばん上の欄では、横長でスクロールの外になった)
				if page.import_confirm.visible or page.import_note.text != S.IMPORT_FAILED or page.import_note.get_index() != page.import_confirm.get_index() - 1:
					err = "bad import text must be refused right under the button"
				page.import_box.text = app.save.export_text()
				page._check_import()
				if err == "" and (not page.import_confirm.visible or page.import_note.text != S.IMPORT_CONFIRM):
					err = "good import text must ask before overwriting"
				# Esc は「もどる」と同じ
				var closed := [false]
				page.closed.connect(func(): closed[0] = true)
				var esc := InputEventKey.new()
				esc.keycode = KEY_ESCAPE
				esc.pressed = true
				page._unhandled_input(esc)
				if err == "" and not closed[0]:
					err = "Esc must close the save data sheet"
				if err == "" and page.erase_confirm.visible:
					err = "erase needs a first press"
			page.free()
	app.free_nodes()
	return err


# E-19: 通知の待ちは 4 つまで。超えた分は出さない。
func test_toast_queue() -> String:
	var toast = ToastPart.new()
	root.add_child(toast)
	toast.size = Vector2(370, 76)
	for i in 8:
		toast.push("name %d" % i)
	# 1 つ目は表示中、待ちは 4 つまで(2 つ目から 5 つ目)
	var err := "" if toast.busy and toast.queue.size() == 4 else "queue size %d" % toast.queue.size()
	toast.free()
	return err


# 画面を含む全部のスクリプトが、構文エラーなしで読み込める(画面のコードはほかのテストが触らないため)。
func test_all_scripts_load() -> String:
	for dir in ["res://core", "res://ui", "res://save", "res://audio", "res://net"]:
		for file in _gd_files(dir):
			var script = load(file)
			if script == null or not script.can_instantiate():
				return "cannot load " + file
	return ""


# ---- 追補 1(ブラックジャックとポーカー) ----

# 数字(1 = A … 13 = K)とマークから札の番号を作る。
func _c(rank: int, suit: int = 0) -> int:
	return suit * 13 + rank - 1


# 配る順(プレイヤー、ディーラー、プレイヤー、ディーラー、その後に引く札)に数字を並べた山札で、勝負を 1 つ作る。
func _bj(ranks: Array, bet: int = 100):
	var cards := PackedInt32Array()
	for i in ranks.size():
		cards.append(_c(ranks[i], i % 4))
	return BJ.new(cards, bet)


# AC-A1: 合計の計算と、11 と数えている A が残っているか。
func test_bj_totals() -> String:
	for c in [[[1, 13], 21, true], [[1, 1, 9], 21, true], [[1, 6, 13], 17, false], [[13, 12, 2], 22, false], [[1, 6], 17, true], [[11, 12], 20, false], [[1, 1], 12, true]]:
		var v := BJ.value(c[0].map(func(r): return _c(r)))
		if v["total"] != c[1] or v["soft"] != c[2]:
			return "%s -> %s" % [str(c[0]), str(v)]
	return ""


# AC-A2: 最初の 2 枚で 21。
func test_bj_naturals() -> String:
	for c in [[[1, 9, 13, 7], 100, "natural", 250], [[1, 9, 13, 7], 10, "natural", 25], [[1, 1, 13, 13], 100, "push", 100], [[9, 1, 7, 13], 100, "lose", 0]]:
		var h = _bj(c[0], c[1])
		if not h.done or h.result != c[2] or h.returned != c[3]:
			return "%s -> %s %d" % [str(c[0]), h.result, h.returned]
	return ""


# AC-A3・AC-A4: ディーラーの引き方と、勝ち・負け・引き分け・バーストの戻り。
func test_bj_stand_and_hit() -> String:
	# [山札, ヒットの回数, 結果, 戻り, ディーラーの枚数]
	for c in [
		[[10, 10, 9, 6, 5], 0, "lose", 0, 3],
		[[10, 1, 9, 6, 5], 0, "win", 200, 2],
		[[10, 10, 9, 7, 5], 0, "win", 200, 2],
		[[10, 10, 7, 9], 0, "lose", 0, 2],
		[[10, 10, 8, 8], 0, "push", 100, 2],
		[[10, 10, 7, 6, 13], 0, "win", 200, 3],
		[[10, 10, 6, 6, 13], 1, "bust", 0, 2],
		[[5, 10, 6, 7, 13], 1, "win", 200, 2],
		[[2, 10, 3, 6, 4, 5, 2], 2, "", 0, 2],
	]:
		var h = _bj(c[0])
		if h.done:
			return "%s must not end on the deal" % str(c[0])
		for i in c[1]:
			h.hit()
		if c[2] == "":
			if h.done:
				return "%s must still be open after %d hits" % [str(c[0]), c[1]]
			continue
		# ヒットで 21 か 22 以上になったら、スタンドを待たずに勝負が付く(FR-A12)
		if c[1] > 0 and not h.done:
			return "%s must end by itself" % str(c[0])
		h.stand()
		if h.result != c[2] or h.returned != c[3] or h.dealer.size() != c[4]:
			return "%s -> %s %d dealer %d" % [str(c[0]), h.result, h.returned, h.dealer.size()]
		h.hit()
		h.stand()
		h.double_down()
		if h.returned != c[3] or h.player.size() != 2 + c[1]:
			return "%s changed after the end" % str(c[0])
	return ""


# AC-A5: ダブル。
func test_bj_double() -> String:
	var h = _bj([5, 10, 6, 7, 13])
	if not h.can_double(100) or h.can_double(99):
		return "can_double must compare the wallet with the bet"
	h.double_down()
	if not h.done or h.bet != 200 or h.player.size() != 3 or h.result != "win" or h.returned != 400:
		return "double win: %s bet %d returned %d" % [h.result, h.bet, h.returned]
	h = _bj([10, 10, 6, 6, 13])
	h.double_down()
	if h.result != "bust" or h.returned != 0 or h.bet != 200 or h.dealer.size() != 2:
		return "double bust: " + h.result
	h = _bj([2, 10, 3, 6, 4, 5, 2])
	h.hit()
	if h.done or h.can_double(1000):
		return "no double after the third card"
	h.double_down()
	if h.bet != 100 or h.player.size() != 3:
		return "double_down after a hit must do nothing"
	return ""


# AC-A8・AC-A9・E-A10: 持ち点の出し入れと補充。どれも保存される。
func test_casino_wallet() -> String:
	var store = _fresh_store()
	if store.data["casino"]["wallet"] != B.WALLET_START or store.casino_refill():
		return "a new save starts at WALLET_START without a refill"
	if store.casino_pay(0) or store.casino_pay(B.WALLET_START + 1) or store.data["casino"]["wallet"] != B.WALLET_START:
		return "pay must refuse 0 and more than the wallet"
	if not store.casino_pay(100) or SaveStore.new(TEST_SAVE).data["casino"]["wallet"] != 900:
		return "pay must take the bet and save"
	store.casino_settle(250, {"bj_hands": 1, "bj_wins": 1, "bj_naturals": 1})
	var c: Dictionary = SaveStore.new(TEST_SAVE).data["casino"]
	if c["wallet"] != 1150 or c["wallet_peak"] != 1150 or c["bj_hands"] != 1 or c["bj_wins"] != 1 or c["bj_naturals"] != 1:
		return "settle: " + str(c)
	store.casino_settle(0, {"bj_hands": 1})
	if store.data["casino"]["wallet"] != 1150 or store.data["casino"]["bj_hands"] != 2 or store.data["casino"]["bj_wins"] != 1:
		return "a loss must only count the hand"
	store.data["casino"]["wallet"] = B.WALLET_MAX - 10
	store.casino_settle(100, {})
	if store.data["casino"]["wallet"] != B.WALLET_MAX or store.data["casino"]["wallet_peak"] != B.WALLET_MAX:
		return "the wallet must stop at WALLET_MAX"
	store.data["casino"]["wallet"] = B.BET_CHOICES[0]
	if store.casino_refill() or store.data["casino"]["refills"] != 0:
		return "no refill while the smallest bet is affordable"
	store.data["casino"]["wallet"] = B.BET_CHOICES[0] - 1
	if not store.casino_refill():
		return "refill below the smallest bet"
	c = SaveStore.new(TEST_SAVE).data["casino"]
	if c["wallet"] != B.WALLET_START or c["refills"] != 1:
		return "refill: " + str(c)
	return ""


# AC-A10: 保存データの casino。古いデータには既定値が入り、壊れた値はその項目だけ戻り、書き出しと消去にも乗る。
func test_casino_save() -> String:
	var want: Dictionary = Codec.defaults()["casino"]
	if want["wallet"] != B.WALLET_START or want["wallet_peak"] != B.WALLET_START or want["pk_best"] != 0 or want.size() != 9:
		return "defaults: " + str(want)
	var old: Dictionary = Codec.defaults("Alice")
	old.erase("casino")
	old["totals"]["runs"] = 3
	var res := Codec.sanitize(old)
	if res["broken"] or res["data"]["casino"] != want or res["data"]["totals"]["runs"] != 3 or res["data"]["settings"]["name"] != "Alice":
		return "a save without casino must get the defaults and keep the rest"
	old["casino"] = {"wallet": -5, "wallet_peak": "x", "refills": 2.5, "bj_hands": 7.0, "bj_wins": B.WALLET_MAX, "pk_best": 10, "junk": 1}
	var got: Dictionary = Codec.sanitize(old)["data"]["casino"]
	if got["wallet"] != B.WALLET_START or got["wallet_peak"] != B.WALLET_START or got["refills"] != 0 or got["pk_best"] != 0:
		return "bad values must fall back: " + str(got)
	if got["bj_hands"] != 7 or not got["bj_hands"] is int or got["bj_wins"] != B.WALLET_MAX or got.has("junk"):
		return "good values must stay: " + str(got)
	old["casino"]["wallet"] = B.WALLET_MAX + 1
	for junk in ["x", 5, [], null]:
		var raw: Dictionary = old.duplicate(true)
		raw["casino"] = junk
		if Codec.sanitize(raw)["data"]["casino"] != want:
			return "casino of a wrong type must reset"
	if Codec.sanitize(old)["data"]["casino"]["wallet"] != B.WALLET_START:
		return "a wallet above WALLET_MAX must reset"
	var store = _fresh_store()
	store.casino_pay(100)
	store.casino_settle(250, {"bj_hands": 1, "bj_wins": 1})
	var back := Codec.from_export(store.export_text())
	if not back["ok"] or back["data"]["casino"] != store.data["casino"] or back["data"]["casino"]["wallet"] != 1150:
		return "export and import must carry casino"
	store.erase_all()
	if store.data["casino"] != want:
		return "erase must reset casino"
	return ""


# 追補 2 AC-B7: トライピークスの場の重なり・取れる札・点・全部取った・手詰まり。
func test_tripeaks_rules() -> String:
	for c in [[0, [3, 4]], [2, [7, 8]], [3, [9, 10]], [4, [10, 11]], [5, [12, 13]], [8, [16, 17]], [9, [18, 19]], [17, [26, 27]], [18, []], [27, []]]:
		if TriPeaks.covered_by(c[0]) != c[1]:
			return "covered_by(%d) = %s" % [c[0], str(TriPeaks.covered_by(c[0]))]
	var r = TriPeaks.new(_ordered_deck())
	var open := []
	for i in TriPeaks.TABLEAU:
		if r.is_open(i):
			open.append(i)
	if open != range(18, 28) or r.stock_left() != 23:
		return "only the bottom row starts open: " + str(open)
	# K と A はつながる。続けて取ると 100、200 と増える
	r.waste = _c(1)
	r.tableau[18] = _c(13)
	r.tableau[19] = _c(12)
	r.tableau[20] = _c(5)
	if not r.can_take(18) or r.can_take(19) or r.can_take(20):
		return "adjacent ranks with K and A joined"
	var g1: int = r.take(18)["gain"]
	var g2: int = r.take(19)["gain"]
	if g1 != B.TP_CARD or g2 != B.TP_CARD * 2 or r.score != B.TP_CARD * 3 or not r.is_open(9) or r.is_open(10) or r.take(19)["result"] != "invalid":
		return "streak points and opening: %d %d" % [g1, g2]
	r.draw()
	if r.streak != 0 or r.stock_left() != 22 or r.best_streak != 2:
		return "drawing must reset the streak"
	# 山のてっぺん: ボーナスが付く
	r.removed[3] = true
	r.removed[4] = true
	r.tableau[0] = (r.waste + 1) % 52 if (r.waste % 13) != 12 else r.waste - 12
	var p: Dictionary = r.take(0)
	if not p["peak"] or p["gain"] != B.TP_CARD + B.TP_PEAK:
		return "peak bonus: " + str(p)
	# 全部取った: 残りの山 1 枚ごとの点
	var c2 = TriPeaks.new(_ordered_deck())
	for i in TriPeaks.TABLEAU - 1:
		c2.removed[i] = true
	c2.waste = _c(6)
	c2.tableau[27] = _c(7)
	c2.take(27)
	if c2.ended != "clear" or c2.score != B.TP_CARD + B.TP_CLEAR + B.TP_STOCK_LEFT * 23:
		return "clear score %d" % c2.score
	# 手詰まり: 山が尽きて、取れる札が無い
	var s = TriPeaks.new(_ordered_deck())
	for i in TriPeaks.TABLEAU:
		s.removed[i] = i != 18
	s.tableau[18] = _c(1)
	s.stock = PackedInt32Array([_c(7)])
	s.draw()
	if s.ended != "stuck" or s.draw()["result"] != "invalid" or s.take(18)["result"] != "invalid":
		return "stuck when the stock is empty and nothing fits"
	# 保存データ(E-B8): 無い・壊れた項目は既定値
	var raw := Codec.defaults()
	raw.erase("tripeaks")
	if Codec.sanitize(raw)["data"]["tripeaks"] != {"games": 0, "clears": 0, "best": 0}:
		return "a save without tripeaks gets defaults"
	raw["tripeaks"] = {"games": -1, "clears": 3, "best": "x"}
	if Codec.sanitize(raw)["data"]["tripeaks"] != {"games": 0, "clears": 3, "best": 0}:
		return "broken tripeaks fields fall back one by one"
	return ""


# 追補 2 AC-B8・FR-P11: 画面を両方の配置に組み、札は画面に収まり、表の札の当たりは縦 96 以上。終えたら 1 回だけ記録し、途中で戻った回は記録しない。
func test_tripeaks_screen() -> String:
	Tokens.apply_settings({})
	var app := StubApp.new(_fresh_store(), root)
	app.sfx.set_volume(0)
	var t = TriPeaksScreen.new()
	t.setup(app)
	root.add_child(t)
	var err := ""
	for l in [true, false]:
		t.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
		var screen := Rect2(Vector2.ZERO, PlayLayout.size(l))
		for i in TriPeaks.TABLEAU:
			if err == "" and (not screen.encloses(t.card_rect(i)) or t.hit_rect(i).size.y < 96):
				err = "card %d must fit and be easy to hit (%s)" % [i, "landscape" if l else "portrait"]
		# 同じ段の札は重ならない
		for i in range(18, 27):
			if err == "" and t.card_rect(i).intersects(t.card_rect(i + 1)):
				err = "bottom row cards overlap"
	var backs := []
	t.back_pressed.connect(func(): backs.append(1))
	# 1 枚だけ残して取ると、全部取ったで終わり、記録は 1 回
	for i in TriPeaks.TABLEAU - 1:
		t.rules.removed[i] = true
	t.rules.waste = _c(6)
	t.rules.tableau[27] = _c(7)
	t.last_input_frame = -1
	t.take(27)
	var tp: Dictionary = app.save.data["tripeaks"]
	if err == "" and (not t.end_layer.visible or tp["games"] != 1 or tp["clears"] != 1 or tp["best"] != t.rules.score):
		err = "a finished game must be recorded once: " + str(tp)
	t._finish()
	if err == "" and tp["games"] != 1:
		err = "a game must not be recorded twice"
	# もう一度 → 途中で戻ると記録しない
	t._new_game()
	t.last_input_frame = -1
	t.draw_stock()
	t.back.pressed.emit()
	if err == "" and (backs.size() != 1 or tp["games"] != 1 or t.end_layer.visible):
		err = "leaving in the middle must not record"
	t.free()
	app.free_nodes()
	return err


# 追補 2 §9.5・AC-B6: ダブルアップの戻りは当たりにくさで決まり、どの表の札でも平均が賭けた点と釣り合う(切り捨ての分だけ下回る)。
func test_double_up() -> String:
	var stake := 4800
	for shown in range(1, 14):
		for side in ["H", "L"]:
			var probe = DoubleUp.new(_ordered_deck([_c(shown)]), stake)
			var q: int = probe.quote(side)
			if (shown == 13 and side == "H") or (shown == 1 and side == "L"):
				if q != 0 or probe.play(side)["result"] != "invalid":
					return "no winning card means no quote: %d %s" % [shown, side]
				continue
			var total := 0
			var nexts := 0
			for nx in 52:
				if nx == _c(shown):
					continue
				var d = DoubleUp.new(_ordered_deck([_c(shown), nx]), stake)
				var res: Dictionary = d.play(side)
				var want := q if (side == "H" and nx % 13 + 1 > shown) or (side == "L" and nx % 13 + 1 < shown) else stake if nx % 13 + 1 == shown else 0
				if res["returned"] != want or d.play(side)["result"] != "invalid":
					return "shown %d %s next %d: %s" % [shown, side, nx % 13 + 1, str(res)]
				total += res["returned"]
				nexts += 1
			# 平均の戻り = total / 51。賭けた点より多くならず、1 点より大きくは下回らない
			if total > stake * nexts or total < (stake - 1) * nexts:
				return "average return for %d %s: %d / %d" % [shown, side, total, nexts]
	if DoubleUp.new(_ordered_deck([_c(7)]), 200).quote("H") != 400:
		return "a 7 must pay exactly double"
	return ""


# 追補 2 FR-D5: ダブルアップは 5 回当てたら終わって、賭けの段階に戻る。持ち点は毎回の戻りで増える。
func test_double_up_limit() -> String:
	Tokens.apply_settings({})
	CasinoTable.last_bets.clear()
	var app := StubApp.new(_fresh_store(), root)
	app.sfx.set_volume(0)
	var t = FixedBlackjack.new()
	t.setup(app)
	root.add_child(t)
	t.relayout(true, Rect2(0, 0, 1280, 720))
	t.fixed = PackedInt32Array([_c(10), _c(10, 1), _c(7), _c(6, 1), _c(13)])
	t._deal()
	t._finish_tween()
	t.last_input_frame = -1
	t._act("stand")
	t._finish_tween()
	var err := ""
	var want := 1100
	for i in B.DOUBLE_UP_MAX:
		if err == "" and t.phase != "offer":
			err = "round %d must be offered" % (i + 1)
		t.fixed = _ordered_deck([_c(7), _c(13)])
		t.last_input_frame = -1
		t._double()
		t.last_input_frame = -1
		t._du_pick("H")
		t._finish_tween()
		want += t.du.returned / 2
	if err == "" and (t.phase != "bet" or app.save.data["casino"]["wallet"] != 7300 or want != 7300):
		err = "after %d wins the double up must end: phase %s wallet %d" % [B.DOUBLE_UP_MAX, t.phase, app.save.data["casino"]["wallet"]]
	t.free()
	app.free_nodes()
	return err


# AC-A11: ブラックジャックの卓を両方の配置に組み、勝負を最後まで進める。動きの間と同じフレームの入力は捨てる。
func test_blackjack_screen() -> String:
	Tokens.apply_settings({})
	CasinoTable.last_bets.clear()
	var app := StubApp.new(_fresh_store(), root)
	# 鳴らしたまま終了すると、再生中の音が「残った物」として終了時に報告されることがあるので、鳴らさない
	app.sfx.set_volume(0)
	var t = FixedBlackjack.new()
	t.setup(app)
	var backs := []
	t.back_pressed.connect(func(): backs.append(1))
	root.add_child(t)
	t.relayout(true, Rect2(0, 0, 1280, 720))
	var w: Dictionary = app.save.data["casino"]
	var err := ""
	if t.phase != "bet" or t.bet != B.BET_DEFAULT or t.bet_buttons.size() != 4 or t.back.disabled or not t.deal.visible or t.actions["hit"].visible:
		err = "must open in the betting phase with the default bet"
	# プレイヤー 10・7、ディーラー 10・6、ディーラーが K を引いてバースト
	t.fixed = PackedInt32Array([_c(10), _c(10, 1), _c(7), _c(6, 1), _c(13)])
	t._deal()
	if err == "" and (t.phase != "play" or not t.busy or SaveStore.new(TEST_SAVE).data["casino"]["wallet"] != 900 or t.wallet_num.text != "900"):
		err = "deal must take the bet and save it at once"
	t._back()
	if err == "" and not backs.is_empty():
		err = "back must not work during a hand"
	t._finish_tween()
	if err == "" and (t.busy or t.totals["player"].text != "17" or t.totals["dealer"].text != "10" or not t.back.disabled or t.deal.visible or not t.actions["hit"].visible):
		err = "after the deal: player %s dealer %s" % [t.totals["player"].text, t.totals["dealer"].text]
	# 「配る」と同じフレームなので、印を戻さない 1 回目は捨てる(E-A4)
	t._act("stand")
	if err == "" and t.hand.done:
		err = "second input in the same frame must be dropped"
	t.last_input_frame = -1
	t._act("stand")
	if err == "" and (w["wallet"] != 1100 or w["bj_hands"] != 1 or t.wallet_num.text != "900"):
		err = "the result must be saved at once and shown after the motion"
	t.relayout(false, Rect2(0, 0, 720, 1280))
	# 追補 2 FR-D1: 勝ったので、賭けの段階でなく「ダブルアップ」「受け取る」を出す。その間は戻れない(FR-D7)
	if err == "" and (t.phase != "offer" or t.busy or t.message.text != S.BJ_RESULTS["win"] or t.totals["dealer"].text != "26" or t.wallet_num.text != "1,100" or w["bj_wins"] != 1 or not t.back.disabled or not t.du_offer[0].visible or t.deal.visible):
		err = "win by dealer bust: %s dealer %s wallet %s phase %s" % [t.message.text, t.totals["dealer"].text, t.wallet_num.text, t.phase]
	# ダブルアップ: 戻りの 200 を引いて保存し、表は 7。HIGH は 200 × 48 ÷ 24 = 400。次も 7 で「同じ数字」、200 が戻る
	t.fixed = _ordered_deck([_c(7), _c(7, 1)])
	t.last_input_frame = -1
	t._double()
	# 重ね表示は、配った札より手前に描く(撮影で、手札の札の下に隠れていた)
	if err == "" and t.du_layer.get_index() != t.get_child_count() - 1:
		err = "the double up layer must be drawn above the hand"
	if err == "" and (t.phase != "double" or SaveStore.new(TEST_SAVE).data["casino"]["wallet"] != 900 or not t.du_layer.visible or not t.du_sides["H"].text.contains("+400") or t.du_sides["H"].disabled):
		err = "double up must take the return and show the quote: %s %s" % [t.phase, t.du_sides["H"].text]
	t.last_input_frame = -1
	t._du_pick("H")
	if err == "" and SaveStore.new(TEST_SAVE).data["casino"]["wallet"] != 1100:
		err = "the double up result must be saved before the motion"
	t._finish_tween()
	if err == "" and (t.phase != "bet" or t.du_caption.text != S.DU_RESULTS["same"] or t.wallet_num.text != "1,100" or t.back.disabled):
		err = "a same rank must give the stake back and end the double up: " + t.du_caption.text
	# ダブル: 5・6 に K を引いて 21、ディーラーは 10・7
	t._pick_bet(500)
	t.fixed = PackedInt32Array([_c(5), _c(10, 1), _c(6), _c(7, 1), _c(13)])
	t.last_input_frame = -1
	t._deal()
	# 配る動きの間の入力は捨てる(E-A4)
	t.last_input_frame = -1
	t._act("double")
	if err == "" and (t.hand.bet != 500 or t.rows["player"].size() != 2):
		err = "input during the deal must be dropped"
	t._finish_tween()
	t.last_input_frame = -1
	t._act("double")
	t._finish_tween()
	if err == "" and (w["wallet"] != 2100 or w["wallet_peak"] != 2100 or w["bj_wins"] != 2 or t.rows["player"].size() != 3 or t.stake != 1000 or t.bet != 500 or CasinoTable.last_bets["bj"] != 500):
		err = "double: wallet %d stake %d" % [w["wallet"], t.stake]
	# 勝負が付いたときの増えた点には「戻り」と付ける(賭けた点を含む総額)
	if err == "" and t.delta_label.text != S.DELTA_RETURN % "2,000":
		err = "the return must be labelled: " + t.delta_label.text
	# 勝ったのでダブルアップを持ちかけている。受け取って賭けの段階へ
	t.last_input_frame = -1
	t._take()
	# ダブルに足りない(E-A3)。バーストでは、ディーラーの裏の札を開けない
	w["wallet"] = 150
	t._pick_bet(100)
	t.fixed = PackedInt32Array([_c(10), _c(10, 1), _c(6), _c(6, 1), _c(13)])
	t.last_input_frame = -1
	t._deal()
	t._finish_tween()
	t.last_input_frame = -1
	t._act("double")
	if err == "" and (t.hand.bet != 100 or t.busy or not t.actions["double"].disabled or t.actions["hit"].disabled):
		err = "double must be refused when the wallet is short"
	t._act("hit")
	t._finish_tween()
	if err == "" and (t.message.text != S.BJ_RESULTS["bust"] or w["wallet"] != 50 or t.totals["dealer"].text != "10" or t.rows["dealer"][1].face_up):
		err = "bust: %s wallet %d" % [t.message.text, w["wallet"]]
	# 勝負が付いた直後の「配る」は受けない(連打で、結果を読む前に次が始まらないように)
	Kit.press_guard_ms = 300
	t._end("", Tokens.TEXT, "tap", 0)
	t.last_input_frame = -1
	t._deal()
	Kit.press_guard_ms = 0
	t.quiet_until = 0
	if err == "" and (t.phase != "bet" or w["wallet"] != 50):
		err = "a deal right after the end of a hand must be dropped"
	# E-A2: 払えない点を選んでいたら下げる。払えない選択肢は押せない
	if err == "" and (t.bet != 50 or not t.bet_buttons[2].disabled or t.bet_buttons[1].disabled):
		err = "the bet must drop to what the wallet can pay, got %d" % t.bet
	t._pick_bet(500)
	if err == "" and t.bet != 50:
		err = "a bet above the wallet must not be picked"
	# FR-A2: 賭けられないほど減ったら補充して、1 行知らせる
	w["wallet"] = 5
	t._enter_bet()
	if err == "" and (w["wallet"] != B.WALLET_START or w["refills"] != 1 or t.notice.text == "" or t.wallet_num.text != "1,000"):
		err = "refill on entering the betting phase"
	t._back()
	if err == "" and backs.size() != 1:
		err = "back must work in the betting phase"
	# 最初の 2 枚で 21: すぐ勝負が付き、戻りは 2.5 倍
	t.fixed = PackedInt32Array([_c(1), _c(9, 1), _c(13), _c(7, 1)])
	t.last_input_frame = -1
	t._deal()
	t._finish_tween()
	# 勝ったので、ダブルアップを持ちかける(50 点賭けた戻り 125 の総額が、そのまま次の賭ける点になる)
	if err == "" and (t.phase != "offer" or t.du_amount != 125 or t.message.text != S.BJ_RESULTS["natural"] or w["wallet"] != 1075 or w["bj_naturals"] != 1 or t.totals["dealer"].text != "16"):
		err = "natural: %s wallet %d" % [t.message.text, w["wallet"]]
	t.free()
	app.free_nodes()
	return err


# AC-A6: §6.3 の役。[数字 5 つ, 同じマークか, 役の番号]
func test_poker_hands() -> String:
	if B.POKER_PAYS != [0, 1, 2, 3, 4, 6, 9, 25, 50, 250] or S.POKER_HANDS.size() != B.POKER_PAYS.size():
		return "pays and hand names must have the 10 rows of the table"
	for c in [
		[[10, 11, 12, 13, 1], true, 9],
		[[13, 1, 10, 12, 11], true, 9],
		[[5, 6, 7, 8, 9], true, 8],
		[[1, 2, 3, 4, 5], true, 8],
		[[9, 9, 9, 9, 13], false, 7],
		[[3, 3, 3, 11, 11], false, 6],
		[[2, 5, 9, 11, 13], true, 5],
		[[12, 13, 1, 2, 3], true, 5],
		[[5, 6, 7, 8, 9], false, 4],
		[[1, 2, 3, 4, 5], false, 4],
		[[10, 11, 12, 13, 1], false, 4],
		[[7, 7, 7, 2, 13], false, 3],
		[[4, 4, 9, 9, 13], false, 2],
		[[11, 11, 2, 5, 9], false, 1],
		[[1, 1, 2, 5, 9], false, 1],
		[[10, 10, 2, 5, 9], false, 0],
		[[12, 13, 1, 2, 3], false, 0],
		[[2, 5, 9, 11, 13], false, 0],
	]:
		var hand := []
		for i in 5:
			hand.append(_c(c[0][i], 0 if c[1] else i % 4))
		if Poker.evaluate(hand) != c[2]:
			return "%s flush %s -> %d, want %d" % [str(c[0]), c[1], Poker.evaluate(hand), c[2]]
	return ""


# AC-A7: 交換。残さない札だけが、山札の 6 枚目から順に、左から入れ替わる。交換は 1 回だけ。
func test_poker_draw() -> String:
	# 0〜51 の順の山札: 最初の 5 枚はスペードの A〜5、続きは 6〜
	for c in [[[0, 2], [0, 5, 2, 6, 7], 5], [[0, 1, 2, 3, 4], [0, 1, 2, 3, 4], 8], [[], [5, 6, 7, 8, 9], 8], [[4], [5, 6, 7, 8, 4], 8]]:
		var h = Poker.new(_ordered_deck(), 100)
		if str(h.cards) != str([0, 1, 2, 3, 4]) or h.done:
			return "the deal must be the first 5 cards"
		h.draw(c[0])
		if str(h.cards) != str(c[1]) or not h.done or h.hand_rank != c[2] or h.returned != 100 * B.POKER_PAYS[c[2]]:
			return "hold %s -> %s rank %d returned %d" % [str(c[0]), str(h.cards), h.hand_rank, h.returned]
		h.draw([])
		if str(h.cards) != str(c[1]):
			return "a second draw must do nothing"
	return ""


# AC-A11: ポーカーの卓を両方の配置に組み、勝負を最後まで進める。動きの間と同じフレームの入力は捨てる。
func test_poker_screen() -> String:
	Tokens.apply_settings({})
	CasinoTable.last_bets.clear()
	var app := StubApp.new(_fresh_store(), root)
	app.sfx.set_volume(0)
	var t = FixedPoker.new()
	t.setup(app)
	root.add_child(t)
	t.relayout(true, Rect2(0, 0, 1280, 720))
	var w: Dictionary = app.save.data["casino"]
	var err := ""
	if t.phase != "bet" or t.cards[0].visible or t.pay_mark.visible or t._extra_key(KEY_1):
		err = "must open in the betting phase with no cards"
	# J のペアが配られ、3〜5 枚目を替えると J がもう 1 枚来てスリーカード
	t.fixed = _ordered_deck([_c(11), _c(11, 1), _c(2), _c(5, 1), _c(9, 2), _c(11, 2), _c(3, 3), _c(4, 3)])
	t._deal()
	t.last_input_frame = -1
	t._toggle(0)
	if err == "" and (not t.busy or not t.holds.is_empty() or SaveStore.new(TEST_SAVE).data["casino"]["wallet"] != 900):
		err = "deal must take the bet, and input during the deal must be dropped"
	t._finish_tween()
	if err == "" and (t.busy or t.phase != "play" or t.marked != 1 or not t.pay_mark.visible or not t.cards[4].visible or t.actions["draw"].disabled or not t.back.disabled):
		err = "after the deal the pair of jacks must be marked, got %d" % t.marked
	# 配った後は、残す札の選び方を 1 行で添える
	if err == "" and t.notice.text != S.PK_HINT:
		err = "after the deal the hold hint must show"
	t.last_input_frame = -1
	t._toggle(0)
	# 同じフレームの 2 つ目は捨てる(E-A4)
	t._toggle(1)
	if err == "" and str(t.holds) != str([0]):
		err = "second input in the same frame must be dropped: " + str(t.holds)
	for i in [1, 1, 1]:
		t.last_input_frame = -1
		t._toggle(i)
	if err == "" and (str(t.holds) != str([0, 1]) or not t.hold_marks[1].visible or t.hold_marks[2].visible or t.cards[0].position.y != t.hits[0].position.y - t.HOLD_LIFT or t.cards[2].position.y != t.hits[2].position.y):
		err = "held cards must be marked and lifted: " + str(t.holds)
	# キーの 3 で 3 枚目を残し、もう一度で外す(§7.5)
	t.last_input_frame = -1
	if err == "" and (not t._extra_key(KEY_3) or str(t.holds) != str([0, 1, 2]) or t._extra_key(KEY_SPACE)):
		err = "key 3 must hold the third card"
	t.last_input_frame = -1
	t._extra_key(KEY_3)
	t.last_input_frame = -1
	t._act("draw")
	if err == "" and (w["wallet"] != 1200 or w["pk_hands"] != 1 or w["pk_paid"] != 1 or w["pk_best"] != 3 or t.wallet_num.text != "900"):
		err = "the result must be saved at once and shown after the motion: " + str(w)
	t.relayout(false, Rect2(0, 0, 720, 1280))
	if err == "" and (t.phase != "offer" or t.message.text != S.POKER_HANDS[3] or t.marked != 3 or t.wallet_num.text != "1,200" or not t.holds.is_empty() or t.cards[2].card != _c(11, 2) or t.cards[0].card != _c(11)):
		err = "three of a kind: %s marked %d" % [t.message.text, t.marked]
	# 「受け取る」で賭けの段階に戻る(持ち点はそのまま)
	t.last_input_frame = -1
	t._take()
	if err == "" and (t.phase != "bet" or SaveStore.new(TEST_SAVE).data["casino"]["wallet"] != 1200):
		err = "take must go back to betting and keep the wallet"
	# 役なしを全部残す。いちばん良い役は下がらない
	t.fixed = _ordered_deck([_c(2), _c(5, 1), _c(9, 2), _c(11, 3), _c(13)])
	t.last_input_frame = -1
	t._deal()
	t._finish_tween()
	if err == "" and (t.marked != 0 or t.pay_mark.visible):
		err = "no row may be marked without a hand"
	for i in 5:
		t.last_input_frame = -1
		t._toggle(i)
	t.last_input_frame = -1
	t._act("draw")
	t._finish_tween()
	if err == "" and (t.message.text != S.POKER_HANDS[0] or w["wallet"] != 1100 or w["pk_hands"] != 2 or w["pk_paid"] != 1 or w["pk_best"] != 3 or t.cards[4].card != _c(13)):
		err = "no hand: %s %s" % [t.message.text, str(w)]
	t.free()
	app.free_nodes()
	return err


# AC-A13・D-A9: 画面に出す文言に、チップ・コイン・お金・円・$ の字が無い。
func test_no_money_words() -> String:
	var texts := []
	_texts(load(STRINGS_PATH).get_script_constant_map().values(), texts)
	# このファイルには日本語の文字列を書けないので、文字の番号から言葉を作る
	for codes in [[0x30C1, 0x30C3, 0x30D7], [0x30B3, 0x30A4, 0x30F3], [0x304A, 0x91D1], [0x5186], [0x24]]:
		var word := ""
		for code in codes:
			word += String.chr(code)
		for t in texts:
			if t.contains(word):
				return "strings.gd has a money word: " + t
	return ""


# ---- Phase 6(対戦の接続実験) ----

# 招待か返事の項目を 1 つ作る。候補は、外向き 1 つと、自分の機械 0〜2 つ。
func _invite_items(kind: int, cand_count: int, derived: bool) -> Dictionary:
	var fp := PackedByteArray()
	for i in Invite.FP_SIZE:
		fp.append((i * 37 + cand_count * 11 + kind) % 256)
	var cands := []
	for i in cand_count:
		cands.append({"type": Invite.CAND_SRFLX if i == 0 else Invite.CAND_HOST, "ip": [203, 0, 113, 5 + i], "port": 50000 + i})
	return {
		"kind": kind, "fp": fp, "derived": derived, "ufrag": "" if derived else "Ab+/", "pwd": "" if derived else "abcdefghijklmnopqrstuv+/",
		"cands": cands, "reply_to": 0x1234 if kind == Invite.KIND_ANSWER else 0,
	}


# コードの中身(検査値の 2 バイトを除いたバイト列)。形の崩れたコードを作るのに使う。
func _code_body(code: String) -> PackedByteArray:
	var bytes := Marshalls.base64_to_raw(code.replace("-", "+").replace("_", "/") + "=".repeat((4 - code.length() % 4) % 4))
	return bytes.slice(0, bytes.size() - 2)


# AC-30: 項目 → コード → 項目が元に戻る。1 文字でも違えば落ちる。形の崩れた物で落ち、例外を出さない。
func test_invite_codec() -> String:
	if Invite.crc16("123456789".to_ascii_buffer()) != 0x29B1:
		return "crc16 of 123456789 must be 0x29B1"
	for kind in [Invite.KIND_INVITE, Invite.KIND_ANSWER]:
		for n in [1, 2, 3]:
			for derived in [false, true]:
				var items := _invite_items(kind, n, derived)
				var code := Invite.encode(items)
				var res := Invite.decode(code, kind)
				if code == "" or res["error"] != "" or res["items"] != items or Invite.encode(res["items"]) != code:
					return "round trip kind %d cands %d derived %s: %s" % [kind, n, derived, res["error"]]
				if res["check"] != Invite.crc16(_code_body(code)):
					return "check must be the crc of the body"
				var other: int = Invite.KIND_ANSWER if kind == Invite.KIND_INVITE else Invite.KIND_INVITE
				if Invite.decode(code, other)["error"] != "kind":
					return "a code of the other kind must be told apart"
	var code := Invite.encode(_invite_items(Invite.KIND_INVITE, 1, false))
	for i in code.length():
		var changed := code.substr(0, i) + ("B" if code[i] == "A" else "A") + code.substr(i + 1)
		if Invite.decode(changed, Invite.KIND_INVITE)["error"] == "":
			return "a code with character %d changed must fail" % i
	# 形の崩れた物。中身の位置: 0 = 版と種類、40 = 合言葉 pwd の 1 文字目、64 = 候補の数、66〜69 = IP、70・71 = ポート
	var body := _code_body(code)
	var cases := {"": "bad", "A".repeat(39): "bad", code.substr(0, 20) + "!" + code.substr(21): "bad", code + "=": "bad", code.left(-3): "bad"}
	for change in [[0, 0x21, "version"], [0, 0x13, "bad"], [1, 2, "bad"], [40, 10, "bad"], [40, 0, "bad"], [64, 0, "bad"], [64, 4, "bad"], [65, 3, "bad"]]:
		var b := body.duplicate()
		b[change[0]] = change[1]
		cases[Invite.pack(b)] = change[2]
	for zeroed in [[66, 67, 68, 69], [70, 71]]:
		var b := body.duplicate()
		for i in zeroed:
			b[i] = 0
		cases[Invite.pack(b)] = "bad"
	var no_cands := body.slice(0, 64)
	no_cands.append(0)
	cases[Invite.pack(no_cands)] = "bad"
	for text in cases:
		if Invite.decode(text, Invite.KIND_INVITE)["error"] != cases[text]:
			return "decode of a broken code (%d chars) gave %s, want %s" % [text.length(), Invite.decode(text, Invite.KIND_INVITE)["error"], cases[text]]
	# 検査を通らない項目からは、コードを作らない
	for change in [["ufrag", "a\nb"], ["pwd", ""], ["fp", PackedByteArray([1, 2, 3])], ["cands", []], ["reply_to", 5], ["kind", 3],
			["cands", [{"type": 1, "ip": [0, 0, 0, 0], "port": 5}]], ["cands", [{"type": 1, "ip": [10, 0, 0, 1], "port": 70000}]], ["cands", [{"type": 3, "ip": [10, 0, 0, 1], "port": 5}]]]:
		var items := _invite_items(Invite.KIND_INVITE, 1, false)
		items[change[0]] = change[1]
		if Invite.encode(items) != "":
			return "encode must refuse a bad %s" % change[0]
	for junk in [null, 5, "x", [], {}]:
		if Invite.encode(junk) != "" or Invite.to_sdp(junk) != "":
			return "encode and to_sdp must refuse junk"
	# 実験用の足し: 返事だけは、候補 0 個でも作れる(招待は上のとおり作れない)
	var bare := _invite_items(Invite.KIND_ANSWER, 1, false)
	bare["cands"] = []
	var bare_back := Invite.decode(Invite.encode(bare), Invite.KIND_ANSWER)
	if bare_back["error"] != "" or bare_back["items"] != bare or Invite.to_sdp(bare) == "" or not Invite.candidate_lines(bare).is_empty():
		return "an answer without candidates must survive the code"
	return ""


# AC-31: 貼られた文字からコードを取り出す。招待の欄に返事を渡すと、取り違えと分かる。
func test_invite_extract() -> String:
	var code := Invite.encode(_invite_items(Invite.KIND_INVITE, 2, false))
	var url := "https://example.github.io/luck-ladder/?j=" + code
	for text in [url, "hello\n" + url + "\nbye", code, "  " + code + "\r\n", url + "&lab=log", "?lab=log&j=" + code, "see " + code + " ok"]:
		if Invite.extract(text) != code:
			return "extract from: " + text.c_escape().left(60)
	if Invite.extract("no code in this text") != "" or Invite.extract("") != "":
		return "extract must return nothing when there is no code"
	var answer := Invite.encode(_invite_items(Invite.KIND_ANSWER, 1, true))
	var got := Invite.extract("https://example.github.io/luck-ladder/?a=" + answer)
	if got != answer or Invite.decode(got, Invite.KIND_INVITE)["error"] != "kind":
		return "an answer in the invite slot must be reported as the wrong kind"
	return ""


# AC-32 と §9.16 の行き来: 復元した接続情報に仕込んだ改行が入らない。自分の接続情報から項目を取り出せる。
func test_invite_sdp() -> String:
	var items := _invite_items(Invite.KIND_INVITE, 2, false)
	var sdp := Invite.to_sdp(items)
	var lines := sdp.split("\r\n")
	if lines.size() != 16 or lines[15] != "" or not "a=ice-ufrag:Ab+/" in lines or not "a=ice-pwd:abcdefghijklmnopqrstuv+/" in lines or not "a=setup:actpass" in lines:
		return "offer text: " + sdp.c_escape()
	for line in lines:
		if line.contains("\r") or line.contains("\n"):
			return "a line holds a line break"
	if not "a=setup:active" in Invite.to_sdp(_invite_items(Invite.KIND_ANSWER, 1, false)).split("\r\n"):
		return "an answer must be written as active"
	for bad in ["ab\r\na=evil:1", "ab cd", "a\tb", ""]:
		for key in ["ufrag", "pwd"]:
			var broken := items.duplicate(true)
			broken[key] = bad
			if Invite.to_sdp(broken) != "" or not Invite.candidate_lines(broken).is_empty():
				return "to_sdp must refuse %s %s" % [key, bad.c_escape()]
	# 復元した文と候補の行から、同じ項目が取り出せる
	var back := Invite.from_sdp(sdp, Array(Invite.candidate_lines(items)))
	for key in ["fp", "ufrag", "pwd", "cands", "derived"]:
		if back.get(key) != items[key]:
			return "from_sdp(to_sdp) lost " + key
	# 候補の選び方: UDP の IPv4 だけ、外向きを先に、3 つまで
	var cand_lines := [
		"candidate:1 1 udp 2113937151 0a1b2c3d-4e5f-6789-abcd-ef0123456789.local 54400 typ host generation 0",
		"candidate:2 1 udp 2122260223 192.168.1.5 54400 typ host generation 0",
		"candidate:3 1 tcp 1518280447 192.168.1.5 9 typ host tcptype active",
		"a=candidate:4 1 UDP 1686052607 203.0.113.9 61000 typ srflx raddr 192.168.1.5 rport 54400",
		"candidate:5 1 udp 2122197247 2001:db8::1 54401 typ host",
		"candidate:6 1 udp 41885695 198.51.100.7 3478 typ relay raddr 0.0.0.0 rport 0",
		"candidate:7 1 udp 2122260223 192.168.1.5 54400 typ host",
		"candidate:8 1 udp 2122260223 300.1.1.1 54400 typ host",
		"candidate:9 1 udp 2122260223 10.0.0.2 0 typ host",
		"junk", "", "candidate:10 1 udp 2113937151 not-a-uuid.local 54400 typ host",
	]
	var picked := Invite.pick_candidates(cand_lines)
	var want := [{"type": Invite.CAND_SRFLX, "ip": [203, 0, 113, 9], "port": 61000}, {"type": Invite.CAND_HOST, "ip": [192, 168, 1, 5], "port": 54400}]
	if picked != want:
		return "picked candidates: " + str(picked)
	# 実験用の足し: .local の名前の候補は、頼んだときだけ載る。コードと候補の行を行き来しても同じ名前に戻る
	var mdns := {"type": Invite.CAND_MDNS, "name": "0a1b2c3d4e5f6789abcdef0123456789".hex_decode(), "port": 54400}
	picked = Invite.pick_candidates(cand_lines, true)
	if picked != [want[0], mdns, want[1]]:
		return "picked candidates with names: " + str(picked)
	var named := _invite_items(Invite.KIND_ANSWER, 1, false)
	named["cands"] = picked
	var named_back := Invite.decode(Invite.encode(named), Invite.KIND_ANSWER)
	if named_back["error"] != "" or named_back["items"] != named or Invite.pick_candidates(Array(Invite.candidate_lines(named)), true) != picked:
		return "a name candidate must survive the code and the candidate line"
	if not Invite.candidate_lines(named)[1].contains(" 0a1b2c3d-4e5f-6789-abcd-ef0123456789.local 54400 typ host"):
		return "name candidate line: " + Invite.candidate_lines(named)[1]
	# 合言葉を省いた形のコードを読んだら、指紋から作った合言葉で文を書く
	var made := Invite.derive(items["fp"])
	var derived_items := _invite_items(Invite.KIND_INVITE, 2, true)
	derived_items["fp"] = items["fp"]
	if not Invite.is_ice_text(made[0]) or not Invite.is_ice_text(made[1]) or made[0].length() != 4 or made[1].length() != 24:
		return "derived credentials: " + str(made)
	for line in ["a=ice-ufrag:" + made[0], "a=ice-pwd:" + made[1]]:
		if not line in Invite.to_sdp(derived_items).split("\r\n"):
			return "a derived code must use the derived credentials"
	return ""


# 実験用の足し、その 2: IPv6 の候補は、頼んだときだけ載る。コードと候補の行を行き来しても同じアドレスに戻る。
func test_invite_v6() -> String:
	var full := "20010db800000000000000000012abcd".hex_decode()
	for text in ["2001:db8::12:abcd", "2001:0DB8:0:0:0:0:12:ABCD", "2001:db8:0:0::12:abcd"]:
		if Invite.parse_ip6(text) != full:
			return "parse_ip6 of " + text
	if Invite.parse_ip6("::1").hex_encode() != "0".repeat(31) + "1" or Invite.parse_ip6("1::").hex_encode() != "0001" + "0".repeat(28):
		return "parse_ip6 must fill the gap with zeros"
	for text in ["", "1:2:3", "1::2::3", "12345::1", "g::1", "-1::1", "1:2:3:4:5:6:7:8:9", "1:2:3:4:5:6:7::8", "2001:db8:::1", "fe80::1%eth0", "::ffff:192.0.2.1"]:
		if not Invite.parse_ip6(text).is_empty():
			return "parse_ip6 must refuse " + text
	var lines := [
		"candidate:1 1 udp 1677732095 2001:db8::12:abcd 61001 typ srflx raddr :: rport 0",
		"candidate:2 1 udp 1677729535 203.0.113.9 61000 typ srflx",
		"candidate:3 1 udp 2122197247 fe80::1 54401 typ host",
		"candidate:4 1 udp 2122197247 ::1 54401 typ host",
		"candidate:5 1 tcp 1518280447 2001:db8::2 9 typ host tcptype active",
		"candidate:6 1 udp 1677732095 2001:db8::12:abcd 61001 typ srflx",
	]
	var v4 := {"type": Invite.CAND_SRFLX, "ip": [203, 0, 113, 9], "port": 61000}
	var v6 := {"type": Invite.CAND_V6, "ip6": full, "port": 61001}
	if Invite.pick_candidates(lines) != [v4] or Invite.pick_candidates(lines, true) != [v4]:
		return "an IPv6 candidate must not be picked unless asked"
	if Invite.pick_candidates(lines, false, true) != [v4, v6]:
		return "picked with IPv6: " + str(Invite.pick_candidates(lines, false, true))
	var items := _invite_items(Invite.KIND_ANSWER, 1, false)
	items["cands"] = [v6]
	var back := Invite.decode(Invite.encode(items), Invite.KIND_ANSWER)
	if back["error"] != "" or back["items"] != items:
		return "an IPv6 candidate must survive the code"
	var line: String = Invite.candidate_lines(items)[0]
	if not line.contains(" 2001:db8:0:0:0:0:12:abcd 61001 typ srflx") or Invite.pick_candidates([line], false, true) != [v6]:
		return "IPv6 candidate line: " + line
	# 外とつながらない住所(リンクの中だけ、自分の機械、全部 0、長さ違い)は、コードにしない
	for bad in ["fe800000000000000000000000000001", "0".repeat(31) + "1", "0".repeat(32), "20010db8"]:
		items["cands"] = [{"type": Invite.CAND_V6, "ip6": bad.hex_decode(), "port": 61001}]
		if Invite.encode(items) != "":
			return "encode must refuse the IPv6 address " + bad
	return ""


# AC-37: JavaScriptBridge は net/browser_bridge.gd にだけあり、JavaScript の文を文字列で実行していない。
func test_js_bridge_only_in_bridge() -> String:
	var word := "JavaScript" + "Bridge"
	for dir in ["res://core", "res://ui", "res://save", "res://audio", "res://net"]:
		for file in _gd_files(dir):
			var code := _code_only(file)
			if file == "res://net/browser_bridge.gd":
				if code.contains(word + ".eval") or not code.contains(word):
					return "browser_bridge.gd must use the bridge without eval"
			elif code.contains(word):
				return file + " uses " + word
	return ""


# ---- 対戦(Phase 7) ----

func _vs_row(id: int, score: int, last: bool) -> Dictionary:
	var row := {"id": id, "round": 1, "score": score, "pot": 250, "lives": 3, "streak": 2, "draws": 9, "ended": "gameover" if last else ""}
	if last:
		row["best_streak"] = 5
	return row


# AC-33: 9 種類の正しいメッセージが検査を通り、形の崩れた物は落ちる。
func test_net_message() -> String:
	var players := [{"id": 0, "name": "HOST"}, {"id": 1, "name": "AAA"}]
	var results := [{"id": 0, "name": "HOST", "score": 5000, "cleared": true, "draws": 51, "best_streak": 12, "status": "ok"}]
	var good := {
		"hello": NetMsg.hello("AAA"), "lobby": NetMsg.lobby(players, 1), "start": NetMsg.start(NetMsg.make_seed(1700000000, 123456, 1), 180, 1),
		"state": NetMsg.state(_vs_row(1, 500, false)), "final": NetMsg.state(_vs_row(1, 500, true)), "end": NetMsg.end(results),
		"ping": NetMsg.ping(3), "pong": NetMsg.pong(3), "bye": NetMsg.bye("leave"),
	}
	for t in good:
		var m := NetMsg.parse(good[t], 1)
		if m.get("t") != t:
			return "a good %s must pass: %s" % [t, good[t]]
	var st := NetMsg.parse(good["final"], 1)
	if st != {"t": "final", "id": 1, "round": 1, "score": 500, "pot": 250, "lives": 3, "streak": 2, "draws": 9, "ended": "gameover", "best_streak": 5}:
		return "parsed final: " + str(st)
	if typeof(st["score"]) != TYPE_INT or NetMsg.parse(NetMsg.state(_vs_row(1, 0, false)).replace("\"lives\":3", "\"lives\":4"), 1).get("lives") != 4:
		return "numbers must come back as int, and 4 lives is a valid value"
	# 形の崩れた物。state の 1 項目だけを替えて確かめる
	var base := _vs_row(1, 500, false)
	var bad := ["", "not json", "[1,2]", "{}", JSON.stringify({"t": "dance"}), JSON.stringify({"t": 5}), NetMsg.hello("ABCDEFGHI"), NetMsg.hello(""),
		NetMsg.hello("A\nB"), NetMsg.bye("because"), NetMsg.start("LLV:1:2:1", 181, 1), NetMsg.start("LLV:1:2:1\n", 180, 1), NetMsg.start("XX:1", 180, 1),
		NetMsg.lobby([], 0), NetMsg.lobby([{"id": 4, "name": "A"}], 0), JSON.stringify({"t": "ping", "n": "3"}),
		JSON.stringify({"t": "hello", "v": 1, "name": "A", "pad": "x".repeat(B.NET_MSG_MAX)})]
	for change in [["score", -1], ["score", 100000000], ["score", "5"], ["lives", 5], ["lives", -1], ["streak", 52], ["draws", 52], ["id", 4], ["round", 2], ["ended", "won"], ["pot", null]]:
		var row := base.duplicate()
		row[change[0]] = change[1]
		bad.append(NetMsg.state(row))
	bad.append(JSON.stringify({"t": "state", "id": 1, "round": 1, "score": 500}))
	for text in bad:
		if not NetMsg.parse(text, 1).is_empty():
			return "a bad message must be dropped: " + text.left(80)
	# 小数の得点、対戦の外(round 0)での state も落ちる
	if not NetMsg.parse(good["state"].replace("\"score\":500", "\"score\":500.5"), 1).is_empty() or not NetMsg.parse(good["state"], 0).is_empty():
		return "a fractional score and a state outside a match must be dropped"
	return ""


# AC-34: 順位(同点は同じ順位)、final が無い人・切れた人の扱い、ポットが得点に入らないこと。
func test_versus_state() -> String:
	var vs = VersusState.new()
	vs.set_lobby([{"id": 0, "name": "H"}, {"id": 1, "name": "A"}, {"id": 2, "name": "B"}, {"id": 3, "name": "C"}], 0)
	vs.begin("LLV:1:2:1", 180, 1)
	vs.set_own(_vs_row(0, 5000, true))
	if not vs.apply_row(_vs_row(1, 5000, true)) or not vs.apply_row(_vs_row(2, 3000, false)) or not vs.apply_row(_vs_row(3, 0, false)):
		return "rows from rivals must be applied"
	if vs.apply_row(_vs_row(0, 9, false)) or vs.apply_row(_vs_row(1, 9, false)) or vs.players[0]["score"] != 5000 or vs.players[1]["score"] != 5000:
		return "a rival must not change my row, and a row after the final must be ignored"
	if vs.all_done():
		return "two players are still playing"
	# 途中の順位: 5000・5000・3000・0 → 1・1・3・4
	if vs.live_rank(0) != 1 or vs.live_rank(1) != 1 or vs.live_rank(2) != 3 or vs.live_rank(3) != 4 or vs.live_rank(9) != 0:
		return "live ranks must follow the banked scores"
	vs.drop(3)
	var res: Array = vs.results()
	if VersusState.ranks(res) != [1, 1, 3, 4]:
		return "ranks: " + str(VersusState.ranks(res))
	if res.map(func(r): return r["status"]) != ["ok", "ok", "timeout", "disconnected"] or res[2]["score"] != 3000:
		return "statuses: " + str(res)
	if VersusState.solo_first(res, 0) or not VersusState.solo_first([res[0], res[2]], 0) or VersusState.solo_first(res, 2) or vs.connected_count() != 3:
		return "a tied first place is not a solo first"
	if vs.remaining_ms(1000, 1000) != 180000 or vs.remaining_ms(1000, 181500) != 0 or vs.remaining_ms(1000, 61000) != 120000:
		return "remaining time"
	vs.begin("LLV:1:2:2", 0, 2)
	if vs.players.size() != 3 or vs.players[1]["score"] != 0 or vs.players[1]["final"] or vs.remaining_ms(1, 999999) != -1:
		return "a rematch drops the gone player and resets the rest"
	return ""


# AC-35: ホスト 1・ゲスト 2 の通しを、通信を使わない代わりの通信で確かめる。
func test_versus_session() -> String:
	var hub := {}
	var host = Session.new(LoopTransport.new(hub), true, "HOST")
	var a = Session.new(LoopTransport.new(hub), false, "AAA")
	var b = Session.new(LoopTransport.new(hub), false, "BBB")
	var all := [host, a, b]
	var clock := [1000]
	var pump := func(ms: int):
		clock[0] += ms
		for i in 4:
			for s in all:
				s.tick(clock[0])
	var got := {"answers": {}, "ended": {}, "started": 0}
	a.answer_ready.connect(func(code): got["answers"]["a"] = code)
	b.answer_ready.connect(func(code): got["answers"]["b"] = code)
	for s in all:
		s.started.connect(func(_seed, _sec, _round): got["started"] += 1)
		s.ended.connect((func(results, who): got["ended"][who] = results).bind(s.my_name))
	if host.start(180, 1700000000, 5) or not host.open_seat(1) or not host.open_seat(2):
		return "a host cannot start alone, and can open seats"
	pump.call(10)
	if host.seats[1]["state"] != "inviting" or host.seats[1]["code"] == "" or host.seats[1]["code"] == host.seats[2]["code"]:
		return "each seat gets its own invite"
	if a.join("https://example.github.io/luck-ladder/?j=" + host.seats[1]["code"]) != "" or b.join(host.seats[2]["code"]) != "" or a.join("junk") != "bad":
		return "guests must be able to join from an invite"
	if a.join("?j=" + host.seats[1]["code"]) != "":
		return "joining again must work"
	pump.call(10)
	if host.take_answer_text(host.seats[1]["code"]) != "kind" or host.take_answer_text("junk") != "bad":
		return "an invite in the answer slot must be told apart (E-24), junk must be refused (E-25)"
	if host.take_answer_text("?a=" + got["answers"]["a"]) != "" or host.take_answer_text(got["answers"]["b"]) != "" or host.take_answer_text(got["answers"]["a"]) != "bad":
		return "answers must reach their seats, once"
	pump.call(10)
	if host.seats[1]["name"] != "AAA" or host.seats[2]["state"] != "connected" or not a.joined or a.vs.my_id != 1 or b.vs.my_id != 2 or b.vs.players.size() != 3 or b.vs.players[1]["name"] != "AAA":
		return "hello and lobby: " + str(host.seats)
	if not host.start(180, 1700000000, 5) or host.start(180, 1700000000, 5):
		return "start must work once (E-37)"
	pump.call(10)
	var top := Deck.shuffled(host.vs.seed_text).slice(0, 10)
	if got["started"] != 3 or not host.vs.seed_text.begins_with("LLV:") or Deck.shuffled(a.vs.seed_text).slice(0, 10) != top or Deck.shuffled(b.vs.seed_text).slice(0, 10) != top or a.vs.match_sec != 180:
		return "all three must start from the same seed"
	for s in all:
		s.begin_play()
	a.report(_vs_row(1, 500, false))
	pump.call(10)
	if host.vs.players[1]["score"] != 500 or b.vs.players[1]["score"] != 500 or a.vs.players[1]["score"] != 500:
		return "a state must reach the host and the other guest"
	# 席の番号を偽っても、ホストが送り主の席の番号に書き換える
	a.transport.send(0, NetMsg.state(_vs_row(2, 700, false)))
	host.report(_vs_row(0, 900, false))
	pump.call(10)
	if host.vs.players[1]["score"] != 700 or b.vs.players[1]["score"] != 700 or b.vs.players[2]["score"] != 0 or a.vs.players[0]["score"] != 900:
		return "the host must rewrite the id of a relayed state"
	# 1 秒に 21 通送ると切られる
	for i in 21:
		a.transport.send(0, NetMsg.ping(i))
	pump.call(10)
	if host.seats[1]["state"] != "empty" or not host.vs.players[1]["gone"] or not a.host_gone or host.connected_links() != [2]:
		return "a flooding guest must be cut"
	if not got["ended"].is_empty():
		return "the match must still be running"
	# ゲストが切れても、残りの全員が終えれば end が出る。切れたゲストは、自分が終えた時点で手元の値で結果を出す
	host.report(_vs_row(0, 900, true))
	b.report(_vs_row(2, 1200, true))
	a.report(_vs_row(1, 700, true))
	pump.call(10)
	if not got["ended"].has("HOST") or not got["ended"].has("BBB") or not got["ended"].has("AAA") or host.phase != "ended":
		return "end must come out for everyone: " + str(got["ended"].keys())
	var res: Array = got["ended"]["BBB"]
	if res.map(func(r): return [r["id"], r["score"], r["status"]]) != [[0, 900, "ok"], [1, 700, "disconnected"], [2, 1200, "ok"]] or VersusState.ranks(res) != [2, 3, 1]:
		return "results: " + str(res)
	# 「もう一戦」は、残った 2 人で始まる
	if not host.start(0, 1700000100, 6):
		return "a rematch must start"
	pump.call(10)
	if b.vs.round_no != 2 or b.vs.players.size() != 2 or host.vs.players.size() != 2 or b.phase != "playing":
		return "a rematch runs with the players that are left"
	# 何も届かない相手は NET_SILENT_SEC で切断にする(ここでは b の時計だけを止める)
	all = [host]
	pump.call(B.NET_SILENT_SEC * 1000 + 100)
	if host.connected_links() != [] or not host.vs.players[2]["gone"]:
		return "a silent guest must be marked as gone"
	# 代わりの通信は互いを指し合うので、ほどいてから終える
	for s in [host, a, b]:
		s.transport.peers.clear()
	hub.clear()
	return ""


# 部屋で待っている間と結果の画面では、黙っていても NET_SILENT_LOBBY_SEC まで切らない(ブラウザを隠して招待を送る人がいる)。
# 結果の後、ホストは部屋に戻って、席を作り直せる。
func test_versus_lobby_and_reopen() -> String:
	var hub := {}
	var host = Session.new(LoopTransport.new(hub), true, "HOST")
	var a = Session.new(LoopTransport.new(hub), false, "AAA")
	var b = Session.new(LoopTransport.new(hub), false, "BBB")
	var clock := [1000]
	var pump := func(who: Array, ms: int):
		clock[0] += ms
		for i in 4:
			for s in who:
				s.tick(clock[0])
	var answers := {}
	a.answer_ready.connect(func(code): answers["a"] = code)
	b.answer_ready.connect(func(code): answers["b"] = code)
	var err := ""
	host.open_seat(1)
	pump.call([host, a], 10)
	a.join(host.seats[1]["code"])
	pump.call([host, a], 10)
	host.take_answer_text(answers.get("a", ""))
	pump.call([host, a], 10)
	if host.connected_links() != [1]:
		err = "setup: " + str(host.seats)
	# a のブラウザが隠れた(a の時計だけ止まる)。対戦中の上限を過ぎても、待ち合わせ中は切らない
	pump.call([host], B.NET_SILENT_SEC * 1000 + 100)
	if err == "" and host.connected_links() != [1]:
		err = "a silent guest must stay in the lobby"
	# 黙っていた相手を、始めた途端に切らない(始まりから数え直す)
	host.start(120, 1700000000, 5)
	pump.call([host], 10)
	if err == "" and host.connected_links() != [1]:
		err = "starting right after a long silence must not cut anyone"
	pump.call([host, a], 10)
	if err == "" and (a.host_gone or a.phase != "playing"):
		err = "a guest coming back must still be in the match"
	for s in [host, a]:
		s.begin_play()
	host.report(_vs_row(0, 100, true))
	a.report(_vs_row(1, 200, true))
	pump.call([host, a], 10)
	if err == "" and (host.phase != "ended" or a.phase != "ended"):
		err = "the first match must end"
	# 結果の後: ゲストは部屋を開け直せない。ホストは、戻るまでは席を作れず、戻れば作れる
	if err == "" and (a.reopen() or host.open_seat(2) or not host.reopen() or host.reopen() or not host.open_seat(2)):
		err = "only the host can reopen the room, once, and then open seats"
	pump.call([host, a, b], 10)
	b.join(host.seats[2]["code"])
	pump.call([host, a, b], 10)
	host.take_answer_text(answers.get("b", ""))
	pump.call([host, a, b], 10)
	if err == "" and (host.connected_links() != [1, 2] or not b.joined):
		err = "a new guest must be able to join after a match: " + str(host.seats)
	# 結果の画面で待っていたゲストも、次の start で始まる。制限時間も変えられる
	host.start(180, 1700000100, 6)
	pump.call([host, a, b], 10)
	if err == "" and (a.phase != "playing" or b.phase != "playing" or a.vs.players.size() != 3 or a.vs.match_sec != 180 or a.vs.round_no != 2):
		err = "the next match must start for everyone"
	for s in [host, a, b]:
		s.begin_play()
	for s in [host, a, b]:
		var row := _vs_row(s.vs.my_id, 100, true)
		row["round"] = 2
		s.report(row)
	pump.call([host, a, b], 10)
	# 結果の画面でも、NET_SILENT_LOBBY_SEC を過ぎた相手は切る
	pump.call([host], B.NET_SILENT_SEC * 1000 + 100)
	if err == "" and (host.phase != "ended" or host.connected_links() != [1, 2]):
		err = "silent guests must stay while the result is shown: %s %s" % [host.phase, str(host.connected_links())]
	pump.call([host], B.NET_SILENT_LOBBY_SEC * 1000)
	if err == "" and host.connected_links() != []:
		err = "guests silent for NET_SILENT_LOBBY_SEC must be cut"
	for s in [host, a, b]:
		s.transport.peers.clear()
	hub.clear()
	return err


# 期限: 招待は INVITE_TTL_SEC で切れ、返事を渡してから 20 秒つながらなければ失敗にする(FR-39・E-26)。
func test_versus_seat_expiry() -> String:
	var hub := {}
	var host = Session.new(LoopTransport.new(hub), true, "HOST")
	host.tick(1000)
	host.open_seat(1)
	host.tick(1010)
	# 期限の前に作られた返事が、期限の後に届く
	var guest = Session.new(LoopTransport.new(hub), false, "GUEST")
	var got := {"answer": ""}
	guest.answer_ready.connect(func(code): got["answer"] = code)
	if guest.join(host.seats[1]["code"]) != "":
		return "the guest must be able to join"
	for i in 4:
		guest.tick(1010)
	if got["answer"] == "":
		return "the guest must make an answer"
	host.tick(1010 + B.INVITE_TTL_SEC * 1000)
	if host.seats[1]["state"] != "inviting":
		return "an invite lives for INVITE_TTL_SEC"
	host.tick(1011 + B.INVITE_TTL_SEC * 1000 + 1)
	if host.seats[1]["state"] != "expired" or host.seats[1]["code"] != "":
		return "an invite must expire: " + str(host.seats[1])
	if host.take_answer_text(got["answer"]) != "expired" or host.take_answer_text("junk") != "bad":
		return "a late answer must be told apart from an unreadable one"
	host.open_seat(1)
	host.tick(1020 + B.INVITE_TTL_SEC * 1000)
	if host.seats[1]["state"] != "inviting" or host.take_answer_text(got["answer"]) != "bad":
		return "an answer to an old invite must not fit a new one"
	guest.leave()
	hub.clear()
	return ""


# 部屋の画面(FR-35〜FR-40・FR-47): ホストが席の招待を作り、ゲストが招待から返事を作り、返事を渡すとつながる。両方の配置に組める。
func test_room_screen() -> String:
	Tokens.apply_settings({})
	var hub := {}
	var ha := StubApp.new(_fresh_store(), root)
	var ga := StubApp.new(_fresh_store("user://ll_test_save_2.json"), root)
	ha.hub = hub
	ga.hub = hub
	var host_room = RoomScreen.new()
	host_room.setup(ha, "choose")
	root.add_child(host_room)
	var guest_room = RoomScreen.new()
	var err := ""
	var texts := func(room) -> Array:
		return room.frame.find_children("*", "Label", true, false).map(func(l): return l.text) + room.frame.find_children("*", "Button", true, false).map(func(b): return b.text)
	var tick := func():
		for i in 4:
			for app in [ha, ga]:
				if app.session != null:
					app.session.tick(Time.get_ticks_msec())
		host_room._rebuild()
		if guest_room.is_inside_tree():
			guest_room._rebuild()
	if not S.ROOM_MAKE in texts.call(host_room) or not S.ROOM_JOIN in texts.call(host_room) or not S.ROOM_IP_NOTE in texts.call(host_room):
		err = "the first view must offer to make a room or to join, with the address note"
	host_room._make_room()
	tick.call()
	if err == "" and (host_room.mode != "host" or ha.session == null or not ha.session.is_host or texts.call(host_room).count(S.ROOM_INVITE_MAKE) != 3):
		err = "a host room must show three empty seats"
	if err == "" and (not S.HOWTO_RULES[0] in texts.call(host_room) or not S.HOWTO_VERSUS in texts.call(host_room)):
		err = "a room must show how to play (a guest who came by invite never sees the tutorial)"
	# 隠れると切られる秒数は、切る側と同じ値を出す
	if err == "" and not S.HOWTO_AWAY % B.NET_SILENT_SEC in texts.call(host_room):
		err = "a room must warn that leaving the browser for %d seconds cuts you off" % B.NET_SILENT_SEC
	var start_button := func(): return host_room.frame.find_children("*", "Button", true, false).filter(func(b): return b.text == S.ROOM_START)[0]
	if err == "" and not start_button.call().disabled:
		err = "start must be disabled until a guest is connected"
	ha.session.open_seat(1)
	tick.call()
	var url_boxes: Array = host_room.box.find_children("*", "TextEdit", true, false)
	if err == "" and (url_boxes.size() != 1 or not url_boxes[0].text.contains("?j=" + ha.session.seats[1]["code"]) or not S.ROOM_INVITE_COPY in texts.call(host_room)):
		err = "an open seat must show its invite URL"
	# ゲスト: 招待 URL から来て「参加する」
	guest_room.setup(ga, "invited", "?j=" + ha.session.seats[1]["code"])
	root.add_child(guest_room)
	if err == "" and (not S.ROOM_JOIN_GO in texts.call(guest_room) or not S.ROOM_IP_NOTE in texts.call(guest_room)):
		err = "an invited guest must see the join button and the address note"
	guest_room._join(guest_room.query)
	tick.call()
	if err == "" and (guest_room.mode != "guest" or guest_room.answer_code == "" or not S.ROOM_ANSWER_COPY in texts.call(guest_room)):
		err = "joining must produce an answer URL"
	# 招待を返事の欄に貼ると、取り違えと分かる(E-24)。読めない文字は断る(E-25)
	host_room._on_answer_text("?j=" + ha.session.seats[1]["code"])
	if err == "" and host_room.message != S.NET_IS_INVITE:
		err = "an invite pasted as an answer must be told apart"
	host_room._on_answer_text("junk")
	if err == "" and host_room.message != S.NET_UNREADABLE:
		err = "junk must be refused"
	host_room._on_answer_text("https://example.github.io/luck-ladder/?a=" + guest_room.answer_code)
	tick.call()
	if err == "" and (ha.session.seats[1]["state"] != "connected" or not ga.session.joined or start_button.call().disabled or not S.ROOM_WAIT_START in texts.call(guest_room)):
		err = "the answer must connect the seat: " + str(ha.session.seats[1]["state"])
	if err == "" and not (S.ROOM_SEAT_CONNECTED % [2, "GUEST"]) in texts.call(host_room):
		err = "the seat must show the name of the guest"
	for l in [true, false]:
		host_room.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
		guest_room.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
	# 貼り付けが使えないと、入力欄が出る(E-28)
	host_room._on_clipboard(false, "")
	host_room._rebuild()
	if err == "" and (host_room.message != S.NET_PASTE_FAILED or host_room.paste_box == null):
		err = "a refused clipboard must show the input box"
	# 返事を渡すだけのタブ: ブラウザの外では渡せないので、「見つかりません」になる
	var relay = RoomScreen.new()
	relay.setup(ga, "relay", "?a=" + guest_room.answer_code)
	root.add_child(relay)
	relay._process(0.0)
	if err == "" and relay.message != S.RELAY_LOST:
		err = "a relay tab without a room must say so"
	for r in [host_room, guest_room, relay]:
		r.free()
	for app in [ha, ga]:
		app.close_session()
		app.free_nodes()
	hub.clear()
	return err


# 対戦の通し(FR-40〜FR-45・D-29・AC-36): 同じ山札で始まり、手ごとに相手の札が変わり、時間切れで締まり、ランが「対戦」として記録に載る。
func test_versus_play() -> String:
	Tokens.apply_settings({})
	var hub := {}
	var ha := StubApp.new(_fresh_store(), root)
	var ga := StubApp.new(_fresh_store("user://ll_test_save_2.json"), root)
	ha.hub = hub
	ga.hub = hub
	ha.sfx.set_volume(0)
	ga.sfx.set_volume(0)
	var host = ha.make_session(true)
	var guest = ga.make_session(false)
	var got := {"seed": "", "code": "", "host_end": [], "guest_end": []}
	guest.answer_ready.connect(func(code): got["code"] = code)
	host.started.connect(func(seed_value, _sec, _round): got["seed"] = seed_value)
	host.ended.connect(func(results): got["host_end"] = results)
	guest.ended.connect(func(results): got["guest_end"] = results)
	# 部屋の時計は、起動からの時間に大きな数を足して進める(始めた時刻を過去にずらせるように)
	var clock := func() -> int: return Time.get_ticks_msec() + 1000000
	var tick := func():
		for i in 4:
			host.tick(clock.call())
			guest.tick(clock.call())
	host.open_seat(1)
	tick.call()
	guest.join(host.seats[1]["code"])
	tick.call()
	host.take_answer_text(got["code"])
	tick.call()
	if not host.start(120, 1700000000, 7):
		return "the match must start"
	tick.call()
	var plays := []
	for app in [ha, ga]:
		var p = PlayScreen.new()
		p.setup(app, RunState.new(got["seed"]), RunStats.new("versus"), "versus", "2026-11-13", false)
		root.add_child(p)
		p.relayout(true, Rect2(0, 0, 1280, 720))
		plays.append(p)
	var hp = plays[0]
	var gp = plays[1]
	var err := ""
	if hp.rivals.size() != 1 or gp.rivals.size() != 1 or not hp.vs_locked:
		err = "a versus play shows one rival chip and starts locked for the countdown"
	# 対戦は止まらないので、左上のボタンは「一時停止」でなく「抜ける」
	if err == "" and hp.pause_face.get_child(0).text != S.BTN_VS_LEAVE:
		err = "the versus pause button must say leave, not pause"
	hp._act("H", false)
	if err == "" and hp.st.actions != "":
		err = "moves must be ignored during the countdown"
	for p in plays:
		p.vs_start_ms = 0
		p._process(0.0)
	if err == "" and (hp.vs_locked or host.started_ms == 0 or guest.started_ms == 0 or hp.time_label.text != "2:00"):
		err = "the countdown must end and the clock must start: " + hp.time_label.text
	# 当たりそうな側を 1 手。相手の画面の札に、めくった枚数が届く
	var side := "H" if hp.st.winners("H") >= hp.st.winners("L") else "L"
	hp.last_input_frame = -1
	hp._act(side, false)
	hp._finish_all()
	tick.call()
	if err == "" and (hp.st.actions != side or gp.rivals[0].row.get("draws") != 1 or gp.rivals[0].status_text() != S.VS_DRAWS % 1):
		err = "a move must reach the chip on the other screen"
	if err == "" and (ha.save.data["current_run"] != null or ha.save.data["totals"]["runs"] != 0):
		err = "a versus run must not be saved as the run in progress (D-29)"
	for l in [false, true]:
		for p in plays:
			p.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
	if err == "" and (hp.card.size != PlayLayout.rects(true, true)["card"].size or PlayLayout.rects(false, true)["card"].size.y >= PlayLayout.rects(false)["card"].size.y):
		err = "the versus layout must hold after turning, with a smaller card in portrait"
	# 一時停止の代わりに「部屋を出ますか」。確かめの間は手を受けない
	hp._toggle_pause()
	hp.last_input_frame = -1
	hp._act(side, false)
	if err == "" and (hp.pause_layer == null or hp.st.actions != side):
		err = "the leave prompt must block moves"
	hp._toggle_pause()
	# 時間切れ: 両方の時計を進めると、両方が final を送り、ホストが締める
	host.started_ms = clock.call() - 121000
	guest.started_ms = host.started_ms
	tick.call()
	for p in plays:
		p._process(0.0)
	tick.call()
	if err == "" and (not hp.vs_final or not gp.vs_final or got["host_end"].size() != 2 or got["guest_end"].size() != 2 or not hp.wait_label.visible):
		err = "time up must close the match: " + str(got["host_end"])
	if err == "" and got["host_end"][0]["score"] != hp.st.score:
		err = "the pot must not be counted at time up"
	# main がすること: 実績の条件を入れて、ランを数える
	hp.stats.versus_done = true
	hp.stats.versus_players = host.vs.connected_count()
	hp.stats.versus_solo_first = VersusState.solo_first(got["host_end"], 0)
	var info: Dictionary = hp.close_versus()
	var top: Array = ha.save.data["top_runs"]
	if err == "" and (ha.save.data["totals"]["runs"] != 1 or top.is_empty() or top[0]["mode"] != "versus" or ha.save.data["current_run"] != null or not ha.save.data["achievements"].has("A-33")):
		err = "a finished versus run must be recorded as versus (AC-36): " + str(top)
	if err == "" and hp.close_versus() != info:
		err = "closing twice must not count the run twice"
	# INV-17: 保存データに、招待と返事のコードが入らない
	var saved := JSON.stringify(ha.save.data)
	if err == "" and (got["code"] == "" or saved.contains(got["code"])):
		err = "codes must not be saved"
	# 対戦の結果の画面
	var vr = VersusResultScreen.new()
	vr.setup(ha, got["host_end"], info)
	root.add_child(vr)
	for l in [true, false]:
		vr.relayout(l, Rect2(Vector2.ZERO, PlayLayout.size(l)))
	if err == "" and (vr.my_rank < 1 or not vr.rematch.visible or vr.rematch.disabled or vr.wait_label.visible):
		err = "the host must be offered a rematch"
	if err == "" and vr.box.find_children("*", "Button", true, false).filter(func(b): return b.text == S.VS_TO_ROOM).size() != 1:
		err = "the host must be offered the way back to the room"
	# Esc は 1 回目で「もう一度押すと出ます」、続けて 2 回目で出る(1 回で全員を切らない)
	var left := [0]
	vr.leave_pressed.connect(func(): left[0] += 1)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	vr._unhandled_input(esc)
	if err == "" and (left[0] != 0 or vr.leave_button.text != S.ROOM_SURE):
		err = "the first Esc must only ask"
	vr._unhandled_input(esc)
	if err == "" and left[0] != 1:
		err = "the second Esc must leave"
	vr._rematch()
	tick.call()
	if err == "" and (host.phase != "playing" or guest.phase != "playing" or host.round_no != 2):
		err = "a rematch must start the next round"
	vr.free()
	for p in plays:
		p.free()
	for app in [ha, ga]:
		app.close_session()
		app.free_nodes()
	hub.clear()
	return err


# ---- ソースの決まり ----

# AC-19(INV-1〜INV-3・INV-6・INV-15)。
func test_source_rules() -> String:
	var banned := RegEx.create_from_string("\\b(randi|randf|randomize|RandomNumberGenerator|shuffle|pick_random)\\b|\\bfloat\\(|\\b\\d+\\.\\d+\\b")
	for file in _gd_files("res://core"):
		var m := banned.search(_code_only(file))
		if m:
			return file + " contains " + m.get_string()
	var rule_names := RegEx.create_from_string("\\b(BASE|GAIN_CAP)\\b")
	for file in _gd_files("res://ui"):
		if rule_names.search(_code_only(file)):
			return file + " uses BASE or GAIN_CAP"
	var jp := RegEx.create_from_string("\"[^\"\\n]*[\\x{3040}-\\x{30FF}\\x{4E00}-\\x{9FFF}][^\"\\n]*\"")
	for dir in ["res://core", "res://ui", "res://save", "res://audio", "res://net", "res://tests", "res://tools"]:
		for file in _gd_files(dir):
			if file == STRINGS_PATH:
				continue
			var m := jp.search(_code_only(file))
			if m:
				return file + " has a Japanese literal " + m.get_string()
	var shaders := DirAccess.get_files_at("res://shaders")
	var n := 0
	for f in shaders:
		if f.ends_with(".gdshader"):
			n += 1
	if n != 2:
		return "shaders/ must hold exactly 2 shaders, found %d" % n
	return ""


# コメントを除いた本文(行の # から後を落とす。文字列の中の # は使わない前提)。
func _code_only(file: String) -> String:
	var out := PackedStringArray()
	for line in FileAccess.get_file_as_string(file).split("\n"):
		var i := line.find("#")
		out.append(line if i < 0 else line.substr(0, i))
	return "\n".join(out)


func _gd_files(dir: String) -> Array:
	var out := []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for sub in d.get_directories():
		out.append_array(_gd_files(dir.path_join(sub)))
	return out


# v0.9.0 の立体の絵: 札の台と布地が読めて大きさが合う・無い絵は null・アイコンが付く。
func test_art_present() -> String:
	var Kit = load("res://ui/kit.gd")
	var want := {"card_slab": Vector2(120, 175), "felt": Vector2(1280, 720)}
	for n in want:
		var tex: Texture2D = Kit.art(n)
		if tex == null:
			return "missing art " + n
		if tex.get_size() != want[n]:
			return "%s size %s" % [n, tex.get_size()]
	if Kit.art("no-such-art") != null:
		return "missing art must be null"
	if ProjectSettings.get_setting("application/config/icon") != "res://assets/art/icon.png":
		return "icon not set"
	return ""
