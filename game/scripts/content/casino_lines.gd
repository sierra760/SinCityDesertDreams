# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Dealer patter, prompts and refusals for the casino floors.
##
## Each resort has a dealer voice (see ResortThemes). Every voice has at least
## four lines for every event kind in EVENTS. Lines carry no placeholders, so
## the table view can show them as they are. Several resorts share a voice, so
## a voice's lines name no venue; each resort's own welcome is in WELCOMES.
class_name CasinoLines
extends RefCounted

## Event kinds the table view asks for a line about.
const EVENTS: Array[StringName] = [&"deal", &"win", &"lose", &"push", &"blackjack", &"bust",
	&"jackpot", &"spin", &"crash", &"debut"]

# ── Refusals and reasons ─────────────────────────────────────────────────

const NO_CREDIT := "The cage doesn't extend credit to the city."
const UNKNOWN_RESORT := "This floor isn't open."
const UNKNOWN_GAME := "That game isn't played on this floor."
const BETS_CLOSED := "Bets are closed until the round settles."
const UNKNOWN_SPOT := "That bet isn't on this table."
const BET_TOO_SMALL := "A bet has to be at least a dollar."
const OVER_MAXIMUM := "That's over the table maximum."
const NO_BETS := "Place a bet first."
const ACTION_UNAVAILABLE := "That isn't open right now."
const FARO_BOTH_WAYS := "A rank can't be backed and coppered at once."
const BAD_TARGET := "Set the cash-out between 1.01x and 1,000x."
const BAD_MULTIPLIER := "That multiplier isn't on the board."
const MULTIPLIER_FALLS := "The multiplier only climbs."
const ROUND_OPEN := "Finish the round before leaving the table."
const QUIT_SEATED := "Finish the round and leave the table first."

# ── Prompts ──────────────────────────────────────────────────────────────

const ENTER_PROMPT := "F to enter %s"
const ENTER_PROMPT_TOUCH := "Interact to enter %s"
const PLAY_PROMPT := "F to play %s · %s minimum"
const PLAY_PROMPT_TOUCH := "Interact to play %s · %s minimum"
const EXIT_PROMPT := "F to step outside"
const EXIT_PROMPT_TOUCH := "Interact to step outside"
const LEAVE_TABLE := "Leave table"

# ── House rules every table states ───────────────────────────────────────

## The line every table keeps on screen.
const PLAY_MONEY := "Play money only: can't be bought, cashed out or redeemed."
## The same, in full, for the rules sheet.
const PLAY_MONEY_RULE := "Casino funds are virtual city money. They cannot be purchased with real money, withdrawn, exchanged or redeemed for prizes."
## What losing big costs the mayor, for the rules sheet and the large-stake question.
const RECALL_RULE := "Leave a casino having lost more than half of what the city had when you walked in, and voters get a recall election."
const CONFIRM_STAKE_LABEL := "Confirm bet"
const CANCEL_STAKE_LABEL := "Cancel"

## voice -> event kind -> lines
const LINES: Dictionary = {
	&"shopkeeper": {
		&"deal": ["Fresh cards by the coffee pot.", "Five cards, straight from the counter.", "Take your pick, Mayor.", "Let's see what came in with the delivery."],
		&"win": ["A little extra in the grocery bag.", "The till pays out.", "That's a tidy receipt.", "Collect your change, Mayor."],
		&"lose": ["The till keeps this one.", "Nothing on that receipt.", "That's the way the reels land.", "No prize in this bag."],
		&"push": ["Exact change.", "Even at the checkout.", "Your stake comes back.", "Nothing spent, nothing gained."],
		&"jackpot": ["A whole bag of good fortune.", "Now that's a low-down windfall.", "The black hat pays today.", "The till has a surprise for you."],
		&"spin": ["Coffee's hot and reels are ready.", "Give those drums a turn.", "A little luck beside the soda cooler.", "The black hat's on the reels."],
		&"debut": ["Welcome to the Low-Down Lounge.", "Groceries on the left, games on the right.", "Pull up a stool, Mayor.", "Despicable's is open for business."],
	},
	&"assayer": {
		&"deal": [
			"Fresh ore on the scales. Let's see what it weighs.",
			"Cards out of the shoe and onto the felt. Assay begins.",
			"Sample's drawn. Read it slow.",
			"Every claim gets a fair weighing. Here's yours.",
		],
		&"win": [
			"Assays rich. The office pays in full.",
			"That's a paying vein, Mayor. Mark it on the map.",
			"Pure silver, no slag. Collect at the scale.",
			"The numbers hold up. Pay the claim.",
		],
		&"lose": [
			"Fool's ore. The office keeps the sample.",
			"Assays at nothing. Better luck at the next seam.",
			"Mostly rock, I'm afraid. The house takes it.",
			"Low grade. The mine stays open; the claim doesn't.",
		],
		&"push": [
			"Weighs the same going out as coming in. Even.",
			"No gain, no loss. The scale sits level.",
			"A standoff at the assay table. Stakes return.",
			"Balanced to the grain. Take it back.",
		],
		&"blackjack": [
			"Ore's assayed at twenty-one. Pays three to two.",
			"Two cards, twenty-one. That's a bonanza.",
			"Richest sample of the day. Three to two.",
			"Blackjack on the scales. Highest grade we pay.",
		],
		&"bust": [
			"Over twenty-one. The tunnel caved in.",
			"Dug too deep. That claim's gone under.",
			"Too heavy for the scale. Bust.",
			"The seam ran out past twenty-one.",
		],
		&"jackpot": [
			"Mother lode! Ring the bell on the hoist.",
			"That's a king's ransom. Wagons for the silver.",
			"Biggest strike this office has weighed in a year.",
			"Stop the presses at the Dispatch. Mother lode.",
		],
		&"spin": [
			"Wheel's turning. Ore goes where it falls.",
			"Round she goes, like the hoist on the main shaft.",
			"Let it settle. The scale doesn't hurry.",
			"Spinning. Hands off the felt.",
		],
		&"crash": [
			"The timbers gave way. Claim's lost.",
			"Cave-in. The house keeps what's down there.",
			"Shaft collapsed before you got out.",
			"Pressure was too much for the props.",
		],
		&"debut": [
			"Welcome, Mayor. Everything gets weighed here.",
			"A new face at the scales. Bring your ore.",
			"Mayor on the floor. Mind the copper rails.",
			"First claim of the night is the mayor's. Let's assay it.",
		],
	},
	&"conductor": {
		&"deal": [
			"All aboard. Cards are leaving the station.",
			"On time, on the felt. Here's your hand.",
			"Tickets punched. Dealing now.",
			"Next departure, track one. Cards coming down.",
		],
		&"win": [
			"Arriving on time. Collect your winnings at the window.",
			"Express service. You win.",
			"Right on schedule. Pay the passenger.",
			"First-class result. Step down and collect.",
		],
		&"lose": [
			"Missed the connection. The house takes the fare.",
			"That train has left the station.",
			"Wrong platform tonight. Fare's forfeit.",
			"Delayed indefinitely. The house collects.",
		],
		&"push": [
			"Round trip. You end where you started.",
			"Same station, same fare. A push.",
			"Even exchange at the ticket window.",
			"No charge for this ride. Stakes back.",
		],
		&"blackjack": [
			"Twenty-one on the board. Express pays three to two.",
			"Blackjack, track one. Through service, no stops.",
			"Two cards to the end of the line. Three to two.",
			"Golden spike! Blackjack pays.",
		],
		&"bust": [
			"Off the rails past twenty-one.",
			"Overbooked. That hand busts.",
			"Too many cars on the train. Bust.",
			"Ran the signal. That's a bust.",
		],
		&"jackpot": [
			"Golden spike! The whole line heard that.",
			"Jackpot on the departure board.",
			"The special has arrived, and it's carrying silver.",
			"Every bell in the station. That's the big one.",
		],
		&"spin": [
			"Turntable's turning. Stand clear.",
			"Wheels in motion. Hold your tickets.",
			"Signal's green. Here we go.",
			"Rolling now. No boarding while the train moves.",
		],
		&"crash": [
			"Derailed. The house clears the track.",
			"Boiler blew. That ride's over.",
			"End of the line, sooner than planned.",
			"Signal failure. The run is lost.",
		],
		&"debut": [
			"Welcome aboard, Mayor. Tables run on time here.",
			"The mayor's car has arrived. Find a seat.",
			"First passenger of the evening. Tickets, please.",
			"All aboard, Mayor. The cage is to your left.",
		],
	},
	&"foreman": {
		&"deal": [
			"Pour's starting. Cards in the forms.",
			"Shift's on. Dealing the first lift.",
			"Hard hats on. Cards coming down.",
			"Concrete's mixed. Here's the hand.",
		],
		&"win": [
			"Load holds. You win.",
			"Turbines are humming. Pay the man.",
			"Solid footing. That's a winner.",
			"Passed inspection. Collect.",
		],
		&"lose": [
			"Spillway's open. Banker takes it.",
			"Didn't hold the pressure. The house wins.",
			"Cracked in the form. Lost.",
			"Shift's over for that bet.",
		],
		&"push": [
			"Level water both sides. Even.",
			"Pressure's equal. Stakes back.",
			"A dead heat at the gauge.",
			"Nothing gained, nothing lost. Reset the forms.",
		],
		&"blackjack": [
			"Twenty-one on the gauge. Three to two.",
			"Blackjack. That's a clean pour.",
			"Built to spec, two cards. Pays three to two.",
			"Top of the dam. Blackjack.",
		],
		&"bust": [
			"Over capacity. Bust.",
			"Too much water behind it. That hand broke.",
			"Past the rated load. Bust.",
			"Gauge went red. Bust.",
		],
		&"jackpot": [
			"Full power! Every turbine on the line.",
			"That's the whole river coming through. Jackpot.",
			"Lights on across three states. Big win.",
			"Crown of the dam. Jackpot.",
		],
		&"spin": [
			"Turbine's spinning up.",
			"Gates open. Watch it run.",
			"Here comes the flow.",
			"Steady now. Let the wheel do the work.",
		],
		&"crash": [
			"Penstock burst. The run is over.",
			"Overload. Breakers tripped.",
			"Structure failed. The house keeps it.",
			"Spillway took it all.",
		],
		&"debut": [
			"Welcome to the crew, Mayor. Hard hats are optional.",
			"New hand on the crew. Glad to have you.",
			"The mayor's inspecting the floor. Look sharp.",
			"First shift for the mayor. Pick a table.",
		],
	},
	&"flight_director": {
		&"deal": [
			"Countdown is go. Dealing.",
			"Systems nominal. Cards on the pad.",
			"T-minus five. Here's your hand.",
			"Payload loaded. Dealing now.",
		],
		&"win": [
			"We have payout. Mission success.",
			"Stable orbit. You win.",
			"Telemetry confirms a win.",
			"Splashdown on target. Collect.",
		],
		&"lose": [
			"Mission scrubbed. The house recovers the stake.",
			"Lost signal. That bet's gone.",
			"Trajectory's off. The house wins.",
			"Abort, abort. Stake lost.",
		],
		&"push": [
			"Holding at T-minus zero. Even.",
			"Back on the pad. Stakes return.",
			"No lift, no loss. A push.",
			"Orbit decayed to where we started.",
		],
		&"blackjack": [
			"T-minus nothing. Twenty-one, we have payout.",
			"Blackjack. Clean ignition, three to two.",
			"Two-card orbit. Pays three to two.",
			"Twenty-one on the board. Go for payout.",
		],
		&"bust": [
			"Over twenty-one. We've lost the vehicle.",
			"Overburn. Bust.",
			"Past the limit. Mission lost.",
			"Too much thrust. That hand busts.",
		],
		&"jackpot": [
			"Escape velocity! Jackpot.",
			"We're in deep space now. Big win.",
			"Every light on the console. Jackpot.",
			"That's one for the history books, Mayor.",
		],
		&"spin": [
			"Ignition. We have liftoff.",
			"Gimbals free. Here we go.",
			"Spinning up the gyros.",
			"All stations, stand by.",
		],
		&"crash": [
			"Engine cutoff. We've lost the vehicle.",
			"Burn-out. The stake goes with it.",
			"Range safety called it. Lost.",
			"Static fire ends early. Stake lost.",
		],
		&"debut": [
			"Welcome to the console, Mayor. You're go for play.",
			"New flight crew on the floor. Strap in.",
			"The mayor's in the building. All consoles, look sharp.",
			"First mission for the mayor. Pick a station.",
		],
	},
}


## venue -> the dealer's welcome to a mayor new to the tables; it names that
## venue or its own floor.
const WELCOMES: Dictionary = {
	&"arcology_comstock": "Welcome to the Assay Office, Mayor. Everything gets weighed here.",
	&"arcology_junction": "Welcome to the Roundhouse, Mayor. Tables run on time here.",
	&"arcology_boulder": "Welcome to the Powerhouse, Mayor. Hard hats are optional.",
	&"arcology_orbit": "Welcome to Mission Control, Mayor. You're go for play.",
	&"arcology_fix": "Welcome to the Back Room, Mayor. Officially, you were never here.",
	&"arcology_alibi": "Welcome to Six-Week Alibi, Mayor. Everyone here gets a fresh start.",
	&"arcology_velvet": "Welcome to Velvet Wardrobe, Mayor. The Scarlet Salon is yours tonight.",
	&"arcology_afterglow": "Welcome to The Afterglow, Mayor. The best view is from the tables.",
	&"arcology_last": "Welcome to Last Resort, Mayor. The Last Bank is still open.",
	&"arcology_dust": "Welcome to Dust Republic, Mayor. The Common Ground is everyone's.",
	&"arcology_boddy": "Welcome to Boddy's, Mayor. Regulars sit wherever they like.",
	&"arcology_woolier": "Welcome to Woolier Days, Mayor. There's always room at the Family Table.",
	&"arcology_stockgrowers": "Welcome to Stockgrowers, Mayor. The Auction Hall is taking bids.",
	&"arcology_fremont": "Welcome to Fremont Palace, Mayor. Mind the chandeliers; they're secondhand.",
}


## The dealer's first words to a mayor new to the tables: the venue's own
## welcome, or one of its voice's debut lines when it has none.
static func welcome(venue: StringName, voice: StringName, rng: CasinoRng = null) -> String:
	if WELCOMES.has(venue):
		return String(WELCOMES[venue])
	return line(voice, &"debut", rng)


## Every line a voice has for an event kind; [] for unknown pairs.
static func lines(voice: StringName, event: StringName) -> Array:
	var by_event: Dictionary = LINES.get(voice, {})
	return by_event.get(event, [])


## One line for a voice and event. Picks with `rng` when given, otherwise by
## `index` (wrapped), so tests and the table view can choose deterministically.
static func line(voice: StringName, event: StringName, rng: CasinoRng = null, index: int = 0) -> String:
	var options := lines(voice, event)
	if options.is_empty():
		return ""
	var i := rng.below(options.size()) if rng != null else posmod(index, options.size())
	return String(options[i])


## The voice event for a settled outcome's reaction.
static func reaction_event(reaction: String) -> StringName:
	var event := StringName(reaction)
	return event if event in EVENTS else &"lose"


## Whole dollars with thousands separators: 25000 -> "$25,000".
static func money(amount: int) -> String:
	var digits := str(absi(amount))
	var grouped := ""
	while digits.length() > 3:
		grouped = "," + digits.right(3) + grouped
		digits = digits.left(digits.length() - 3)
	return ("-$" if amount < 0 else "$") + digits + grouped


static func below_minimum(minimum: int) -> String:
	return "The table minimum is %s." % money(minimum)


## The cage's refusal with the numbers the mayor needs: the table minimum
## and what the treasury holds.
static func no_credit(minimum: int, funds: int) -> String:
	return "%s Tables here start at %s; the treasury has %s." % [NO_CREDIT, money(minimum), money(funds)]


## The dealer's question before more than half of the treasury goes at risk
## in one round: `stake` is the round's whole stake and `funds` the treasury
## the round began with. `raising` words it for a double or a split. The
## table answers it with its own Confirm bet and Cancel buttons. With a
## keyboard the question also names their keys; with a controller in use
## (`gamepad`) it names the controller's way to answer instead. On a touch
## screen the two buttons say it all.
static func confirm_stake(stake: int, funds: int, keyboard: bool = true, raising: bool = false, gamepad: bool = false) -> String:
	var question := ("Raise this hand to %s of the city's %s?" if raising else "Bet %s of the city's %s?") % [money(stake), money(funds)]
	var answer := ""
	if gamepad:
		answer = " Choose %s or %s; the %s also cancels." % [CONFIRM_STAKE_LABEL, CANCEL_STAKE_LABEL, InputDevice.pad_label(&"back").to_lower()]
	elif keyboard:
		answer = " Y confirms, N cancels."
	return "%s %s%s" % [question, RECALL_RULE, answer]


## The table's word to a mayor who is down more than half of the treasury
## held on entry and can no longer cover the smallest bet in the house.
static func recall_stranded(minimum: int, funds: int) -> String:
	return "The treasury's %s can't cover the %s minimum, so there is no winning it back here. Leave this casino and voters get a recall election." % [money(funds), money(minimum)]


## What became of a round played out while the app was in the background.
## `noun` is the round's name at that game (hand, launch, round); `net` is
## the round's result for the treasury.
static func background_result(game_name: String, noun: String, net: int) -> String:
	var result := "even"
	if net > 0:
		result = "+" + money(net)
	elif net < 0:
		result = money(net)
	return "Your %s %s was played out while you were away: %s." % [game_name, noun, result]


## A round that could not be played out in the background was refunded.
static func background_refund(game_name: String, stake: int) -> String:
	return "Your %s round was called off while you were away; %s came back to the treasury." % [game_name, money(stake)]


static func enter_prompt(resort_name: String, touch: bool = false) -> String:
	return (ENTER_PROMPT_TOUCH if touch else ENTER_PROMPT) % resort_name


static func play_prompt(game_name: String, minimum: int, touch: bool = false) -> String:
	return (PLAY_PROMPT_TOUCH if touch else PLAY_PROMPT) % [game_name, money(minimum)]


static func exit_prompt(touch: bool = false) -> String:
	return EXIT_PROMPT_TOUCH if touch else EXIT_PROMPT
