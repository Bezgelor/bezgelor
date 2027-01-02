defmodule BezgelorData.QuestHoldouts do
  @moduledoc """
  Quest steps that are a holdout: a QuestObjective of type 25 (CompleteEvent) whose `data` is a PathSoldierEvent, the
  wave defence the Soldier path's holdouts use. "Defend the Gate" (4954, objective 7260) names event 85 and
  "Ravenous Dusk" (6900, 12928) event 334.

  That `data` is a PathSoldierEvent and not a PublicEvent rests on the client's tables and on recordings: of the 141
  events the type 25 steps name, 138 are PathSoldierEvent rows (467, 471 and 474 are not) and 97 are PublicEvent rows;
  the attackers' Creature2 rows are described "Q4954 Holdout", "Q6900 Holdout", "Q4023 Holdout", "Q4853 - Holdout"
  (those of 5630 name the quest only); and the recordings show those events' waves and times in the holdout window.

  From the client: the event's kind and times (PathSoldierEvent), the world and the place (the objective's first
  marker, a WorldLocation2, unless the record has a place of its own). From `priv/data/designed_quest_holdouts.json`,
  per step, with its provenance: what starts it, the attackers of each wave, the pause after a wave is beaten, the ring on
  the ground and the lines said. A quest without a record here keeps what it had
  (`BezgelorWorld.Quest.ObjectiveRules.event_stand_in?/1`).

  A step of another type is a holdout when a record says so and names its `event`: the three stones of "Sanctuary
  Enshrined" (6618) are steps to use a unit (type 12, SucceedCSI), whose `data` is that unit, and the recording shows
  that using one starts a holdout. The use alone does not do such a step then
  (`BezgelorWorld.Quest.ObjectiveRules.matches?/3`).

  In a record:

    * `place` (`[x, y, z]`) is where it is fought when that is not at the marker: the two of "Last One In, Shut the Door"
      (4853) are fought round the consoles they start with, the marker is the building's entrance. A step without a
      marker ("Terminated!", 5696) has its `world` in the record too;
    * a wave is a list of `[creature, count]` or `[creature, count, point]`: from one of the record's `points` (`[x, z]`,
      on the terrain where that is at most 10 m from the place's height, else at the place's height; or `[x, y, z]`, at
      its own `y`; several from one stand side by side there), else
      close together at the place; or
      `{"delay_ms", "spawns"}` when its attackers come that long after the wave is announced. A list of points in place
      of one is where they can come from: each comes from one of them, drawn when the wave does, no two of it from the
      same while there are enough. A wave's `one_of` names points, each with its height (`[x, y, z]`), one of which is
      drawn when it comes: all its attackers without a point of their own come in round that one ("Terminated!": each
      wave whole from one of ten). A number after the point, `[creature, count, point, ms]`, brings those that long after
      the others of their wave;
    * a wave's `boss` (a Creature2 of its spawns) makes it a boss wave: the window says "BOSS!", and in the last wave the
      boss's death is the victory (not in a timed holdout), whoever of the others is alive or still to come ("Experiment Extermination", 8914);
    * `at_health` lists the spells an attacker casts on itself in the fight, `[creature, percent, spell]`: each once a fight,
      at the first hit that leaves it alive at or below that share of its health;
    * `items` are what thieves carry off, in an event of a StopTheThieves kind (PathSoldierEventType 7 or 8: the window
      counts them, "Items left"): a unit `creature_id` at each of the places `at` (`[x, y, z]`), turned as `yaws` gives
      in degrees. `thieves` are the attackers who go for them (the others fight the players), `carry` is the Spell4 on
      one who has an item (the client draws the item over his head), `exit` is where he goes with it (`[x, y, z]`; back
      to where he came in without it), at what the spell leaves of his speed, and with `walks` at a walk. A thief who dies
      leaves it where he fell, one who gets away with it is beaten too and the item is gone, and with the last item gone the
      holdout is lost;
    * `also_does` lists other steps of the quest the victory does: "Supply Drop" (7443) has two holdouts of which one is
      enough, each a hidden step of its own beside the step the player sees;
    * `flyover` is a unit `creature_id` that flies along a Spline2 row (`spline`) at `speed` (m/s) from the use or the
      talk that starts it (only with `after_ms` in its `start`), for everybody to see, and is gone at its end (the ship that brings the crates of "Supply Drop");
    * `first_wave_ms` is how long after the start the first wave comes, in place of the event's own time
      (`initialSpawnTime`): with neither, a holdout waits the 10 s of `BezgelorWorld.Path.Holdout`;
    * `marker` is 1 where it is fought at the step's second marker and not at its first;
    * `also_at` lists the other places of a step that has several, each a fight of its own whose victory does the step: what
      is different there (its `start`, `event`, `marker`, `points` and `waves`), the rest is the record's. "Primal
      Transformation" (7924) has two platforms with a console each, and two players can fight on both at a time;
    * `levels` (`[lowest, highest]`) are its attackers' levels where they are not the whole range of their rows;
    * `start` is what starts it: the quest accepted (`accept`), a unit used (`use`) or talked to (`talk`), or an earlier
      step of the quest done (`step`, its `objective_id`). With `"goes": true` the unit used can go from the view of
      those who used it at the victory, by the rule of every used unit; else it stays. With `after_ms` the holdout
      begins that long after the use or the talk ("Electrical Disturbance", 7488);
    * a line is said `at_ms` after what its `on` names: the quest's `accept`, the use or the talk that starts it (`used`;
      to who did it alone, and only with `after_ms` in its `start`; where it opens by itself, as after a lost run, to the
      player it opens for), the `start` (the default), a player's
      `approach` before it, a
      `wave` (the first is 1), or the victory (`won`); a line on a wave `cleared` (its `wave`, the first is 1) is said
      at once, its `at_ms` not read, when that wave has all come and every attacker come so far is dead, before a later
      wave comes; `bubble` keeps it out of the chat; `talking_head` sends it to the players who take part (to those near,
      for an `approach` line) as a communicator pop-up with the creature's portrait instead. A line can name a
      CommunicatorMessages row (`message`) instead of a creature's text: the Datachron plays it to the same players,
      after the row's own delay, which the client keeps. A line can name a story panel's text (`panel`) in the same way:
      the window at the left shows it to them for 5 s, with nobody's name;
    * `poses` lists the people who cower, weep or kneel from the first wave to the end, `[creature, spell, ms]`: the
      Spell4 is a pose ("Cower Pose" 38184, "Cry Pose" 38181, "Cry Kneeling Pose" 38182, "Kneel Pose" 38185), and each
      stands up again `ms` after the end; a fourth number is how long after the start they take it, where that is not
      with the first wave;
    * `walks` lists who goes to a place of their own when it starts (`creature_id`, `at_ms`, `to` `[x, y, z]`, `speed`,
      and `look`, the point they turn to there): they go back to where they stood `back_ms` after the end, and turn as
      they stood there;
    * `leavers` lists who appears after the victory, for each player of it alone, and goes off (`creature_id`, `at`
      `[x, y, z]`, turned to `look` where it is given; `leave_ms` after appearing, along `path` at `speed`): a quest's
      "Personal" copy of somebody who goes from the player's view as the quest is achieved (a visibility gate the server
      applies), or somebody the scene brings in. One can come `appear_ms` after the victory; where an attacker fell
      (`body`, a Creature2 id), whose body goes then, `at` standing in when no body is left or it lies more than
      `body_within_m` from the first point of the `path`; of a `faction` other than its row's; and holding the animation
      of an `emote` (an Emotes row that changes the stand state) where it stands, and that of a `gait` (a VisualEffect row)
      while it walks. A point of the `path` can be
      `{"to", "speed", "wait_ms"}`: gone to at a speed of its own, with a stop there. Who comes
      running first has `come`, the points on the way to `at`: they appear at the first of them (Dorian Walker in
      "Artemis Pinned"). A line on the victory by one of them is said by the copies, each to its own player. With
      `"on": "start"` they are there from the start instead, one for everybody, whom nobody can hurt and who fights
      nobody, and go off at most `leave_ms` after the victory; when the holdout is lost they go at once, or after their
      `lost` spell. Without a `path` (and `speed`) one goes where it stands. One that `dies` is killed at the victory,
      and its body is gone `leave_ms` later. `casts` are the spells such a one casts there: `attackers` is the Spell4
      cast at each attacker as it comes in (the beam that raises the skeletons of "Dark Moodie Magic"); at the `start` (`[spell, creature]`, at that unit) one that is stopped at the end, then on itself one when it
      is `won` and one when it is `lost`, after which it goes off at most `leave_ms` later too. The lines of its creature
      are said by it alone, not by another holdout's. `vanish` (`effects`, `ms`) plays those VisualEffect rows on it at the end of its
      way, `ms` before it is gone. `step` is a QuestObjective of the quest that the copy's arrival at the end of the path
      does for its player ("In Too Deep": Samantha Dustland runs to where she takes the quest in). One who is there from the
      start can come later and from elsewhere too: `appear_ms` after the start, by the points of `come` or along a row of the
      client's Spline2 (`"come": {"spline": id}`, from its first point to its last, which `at` names), at `speed`; there it turns to
      its `look` and holds the `pose` (a Spell4 that is one) until it goes. (What it mutters meanwhile is its
      GossipSet, if it has one: the client plays that by itself);
    * `escape` is who runs for safety at the victory, the unit itself for everybody to see, where the quest's next step is
      to see them away (`creature_id`, after `leave_ms` along `path` at `speed`): at the end of the way that step
      (`objective_id`) is done for the players who won, and they go back to where they stood. The Chief Mineralogist
      (7426) goes from a player's view as that step is done (his visibility prerequisite). Until then he starts no new run;
    * `arrival` lists the attackers who appear with a spell, `[creature, spell]`: each casts it on itself as it comes (the
      green flash of the probes of "Heresy Cubed", "Exo-Lab - Teleport In - Fluff Spell" 29569);
    * `hidden` lists the creatures that are out of its players' view while it runs (the microphone of "Darkspur Karaoke");
    * `auras_off` lists the Spell4 auras the victory takes off each player of it;
    * `followers` names the units (`of`) a player on the quest uses (rounds up) to bring along: each one used becomes a
      unit of `as` that follows them, under the aura `aura` (the round-up's mark), up to as many as it has `defenders`,
      and those of its players go when it starts, and its defenders come from where they stood;
    * `look` is the StandState of the unit it starts with (an animated prop has a look per state), `[idle, running]`: the
      screen of an Exo-Lab console is red (4, State1), and green while its defence runs (3, State0). A third number is
      how many ms the running one lasts, where that is not until the end (a flare that burns out);
    * `vigor` (true) gives who takes part the "[Holdout Buff] Vigor" (Spell4 33794) from its start to its end: not every
      holdout does, so its record says it;
    * `through` (`[x, y, z]`) is the doorway the attackers run through, side by side, before they go for the players
      ("Breaking and Entering": straight at a player inside they would pass through the wall);
    * `loot` (false) is for attackers who drop nothing: a recording shows none after their deaths. Their experience stays;
    * `experience` lists the attackers (Creature2 ids) whose deaths give experience, where a recording shows that the others'
      give none (of "Primal Extraction", 6995, Matron Althea alone does); without it all do;
    * `chatter` lists who mutters while a player whose step is not done is near, before the holdout and during it: one of
      `text_ids`, picked at random, every `every_ms` (`[least, most]`), as a bubble;
    * `defenders` are who its players protect, in an event of a Defend kind (PathSoldierEventType 1 or 3: the window
      shows their health, and their death loses it): one at each of the places `at` (`[x, y, z]`), turned to the unit it
      starts with (its place where it starts with none) or, where `yaws` gives one in degrees for each place, that way, of `creature_id` (the same at every place) or of `creatures`
      (one for each place, in order). They appear as it starts. Where `cast` (`spell`, `after_ms`) is given they cast
      that Spell4 at the unit it starts with from `after_ms` on, and again as each cast ends (every 1 s for a spell
      without a cast time). They go as it ends, won or lost: at once, or where `leave` (`after_ms`, a `speed` above 0,
      and `to` `[x, y, z]` or `distance`) is given, they run there (`to`), or that far straight out from the place
      (`distance`), and go when they are there (`after_ms` can be a list, one for each place, for those who go one
      after another); a `leave` without a `speed` has them stand where they are until then; meanwhile no new run of it starts, so a record with `leave` has no
      `poses` or `walks` (one due then would be skipped). A line of the record by one of them is said while they are
      there. Where `arrive` (`from`, a point `[x, y, z]` for each place, a `speed` above 0, and where wanted `look`, a
      point for each place, and `pose`, a Spell4) is given, they appear at those points and run to their places, turn
      there to their `look` and take the pose until it ends. `splines` in place of `from` names a Spline2 row of the client for
      each: they go along it, from its first point to its last, which `at` names (the drills of "Primal Extraction"). Where `works` (`emote`, `back_ms`) is given, they work from
      `after_ms` (0) after they appear, in the pose of that Emotes row (`modelSequenceIdStandState`): one that is hit
      stands up, weapon in hand, and works again once nobody has hit it for `back_ms`, and until it runs off after the victory. Where `attacked` (`share`, `every_ms`, and where wanted
      `text_ids`, a list for each place) is given, the attackers go for them, not for the players, until a player
      hurts them: each picks one (or all go for the one at the place `target`, numbered from 1, while it lives), comes
      within reach of it and attacks it every `every_ms`, which takes that `share` of its health
      (0 to 1); as it begins, or where `spells` are named as the last execution of one that hurts lands, the one attacked
      says one of its `text_ids`, picked at random. An attacker whose hits cost
      another share has it in `shares` (Creature2 id to share). `spells` (`creature_id`, `spell`, `shares`, and where
      wanted `waves`, numbered from 1, and `of_wave`, how many of a wave at most do it, the first in range) names the
      Spell4 an attacker opens with, once, as its defender comes in its range: `shares` is what each of its executions costs, in their order (0 for one that hurts nobody).
      `health` is the share of their health they come in with (one for all, or one for each place). `mends_ms` is how
      long after every attacker come so far is dead, with a wave still to come, they have that much again. `{"starter": true}` in place of the creatures and places
      makes the unit it starts with the one attacked, in an event of any kind: it is not in the window, never dies of
      it, and has all its health again as the run ends;
    * `cries` lists what its attackers shout, in a bubble only: when they come (`fight`), at their own death (`death`) or
      when they kill a player who takes part (`kill`), one of `text_ids` at random, `chance` times in 100. The texts and
      the chances are the client's Creature2ActionText rows, which the extracted tables do not have. With `distinct`,
      those who come together shout different ones while there are any left;
    * `deliveries` is what the machine its players guard sends out while it runs (the constructs of "Welcoming
      Committee"): from `first_ms` after the start, one every `every_ms`, the next of `creatures` along the next of
      `splines` (Spline2 rows of the client, each list from its start again), at `speed` (m/s) from the row's first
      node, after that node's delay, to the one with event 100, where it is gone. They fight nobody and nobody can hurt
      them; when the holdout ends no more come out, and those on their way go to the end of it. `machine` is the
      machine itself, where it is only there while the holdout runs: the unit `creature_id`, shown as `display_info` and turned by `yaw` (radians, 0 without it),
      comes in at the holdout's place as it starts, with the VisualEffect `comes`, opens (StandState State1)
      `opens_ms` later, and at the end plays the VisualEffect `leaves` and is gone `gone_ms` after it;
    * `props` are what stands there only while it runs (the two drills the scouts of "Stop the Scouts" come out of): one
      unit `creature_id` at each of the places `at` (`[x, y, z]`), turned as `turns` gives in degrees for each:
      a yaw, or `[yaw, pitch, roll]` for one that leans. They appear as it starts, in the StandState `stand` (3, State0, without it), and nobody can hurt them. With `opens_ms`
      they open (the StandState `open`) that long after the start, and with `shuts_ms` they shut (`stand` again) that
      long after the end; `gone_ms` after the end they are gone. (A Chua Drill is in the ground in State0, stands in
      State1 and has its hatches open in State2; a drop pod is in the air in State0, and falls and opens on Stand, 0.);
    * `yields` lists the attackers who give up instead of dying, `{"creature_id", "below_pct", "lines"}`: at the hit that
      leaves one below that share of its health it kneels and says one of the lines (the first to give up after a wave has
      come the first of them, the others any other), then it turns to the record's
      `friendly_faction` and walks towards its `exit` (`[x, y, z]`) and is gone.

  `BezgelorWorld.Scripts.QuestHoldouts` starts them, `BezgelorWorld.Scripts.PathHoldout` runs them.
  """

  alias BezgelorData.Store

  @file_name "designed_quest_holdouts.json"

  @typedoc "Where an attacker comes in: on the ground there, or at that height."
  @type point :: {float(), float()} | {float(), float(), float()}

  @typedoc "What a holdout is known by: its QuestObjective, with a number for another place of the same step."
  @type id :: pos_integer() | {pos_integer(), pos_integer()}

  @typedoc """
  A holdout's plan, in the shape of a Soldier holdout's (`BezgelorData.Paths.holdout/1`) with what a quest adds. `start`
  is `:accept` (the quest accepted), `{:use, creature2_id}` (the unit used), `{:talk, creature2_id}` (talked to) or
  `{:step, objective_id}` (that step of the quest done). A wave's `from` has, for each of its attackers in the order of
  `spawns`, the point it comes from, `{x, z}` (on the ground) or `{x, y, z}`, `{:any, points}` (one of them) or nil (at
  the place, or at the point drawn from the wave's `one_of` when that is not empty), and its
  `late_ms` how long after the others of the wave it comes. `at_marker?`: is the place the one
  the step marks on the map? `step_id` is the QuestObjective the victory does. `objective_id` is what the holdout is known
  by, in its run, its timers and its signals: the same id, and `{step_id, 2}` for a step's second place (`also_at`).
  """
  @type t :: %{
          objective_id: id(),
          step_id: pos_integer(),
          quest_id: pos_integer(),
          name: String.t(),
          event: pos_integer(),
          type: non_neg_integer(),
          initial_spawn_time: non_neg_integer(),
          max_time_between_waves: non_neg_integer(),
          max_event_time: non_neg_integer(),
          world: pos_integer(),
          position: {float(), float(), float()},
          at_marker?: boolean(),
          start: :accept | {:use | :talk | :step, pos_integer()},
          starter_goes?: boolean(),
          items:
            %{
              creature_id: pos_integer(),
              places: [%{at: {float(), float(), float()}, yaw: float()}],
              thieves: [pos_integer()],
              carry: pos_integer(),
              exit: {float(), float(), float()} | nil,
              walks: boolean()
            }
            | nil,
          also_does: [pos_integer()],
          flyover: %{creature_id: pos_integer(), spline: pos_integer(), speed: float()} | nil,
          start_after_ms: non_neg_integer(),
          ring: pos_integer() | nil,
          clear_pause_ms: non_neg_integer(),
          levels: {pos_integer(), pos_integer()} | nil,
          waves: [
            %{
              wave: non_neg_integer(),
              boss: boolean(),
              boss_creature: pos_integer() | nil,
              spawns: [{pos_integer(), pos_integer()}],
              from: [point() | {:any, [point()]} | nil],
              one_of: [{float(), float(), float()}],
              late_ms: [non_neg_integer()],
              delay_ms: non_neg_integer()
            }
          ],
          at_health: %{pos_integer() => [{number(), pos_integer()}]},
          vigor?: boolean(),
          loot?: boolean(),
          experience: [pos_integer()] | nil,
          through: {float(), float(), float()} | nil,
          defend: [pos_integer()],
          defend_at: [{float(), float(), float()}],
          defend_yaws: [float()] | nil,
          defend_cast: %{spell: pos_integer(), after_ms: non_neg_integer()} | nil,
          defend_leave:
            %{
              after_ms: [non_neg_integer()],
              speed: float() | nil,
              to: {float(), float(), float()} | nil,
              distance: float() | nil
            }
            | nil,
          auras_off: [pos_integer()],
          followers: %{of: [pos_integer()], as: pos_integer(), aura: pos_integer() | nil} | nil,
          yields: %{pos_integer() => %{below_pct: number(), lines: [pos_integer()]}},
          exit: {float(), float(), float()} | nil,
          friendly_faction: pos_integer() | nil,
          defend_arrive:
            %{
              from: [{float(), float(), float()}],
              splines: [pos_integer()] | nil,
              speed: float(),
              look: [{float(), float(), float()}] | nil,
              pose: pos_integer() | nil
            }
            | nil,
          defend_works:
            %{emote: pos_integer(), after_ms: non_neg_integer(), back_ms: pos_integer()} | nil,
          defend_attacked:
            %{
              share: float(),
              every_ms: pos_integer(),
              target: non_neg_integer() | nil,
              text_ids: [[pos_integer()]] | nil,
              shares: %{pos_integer() => float()},
              spells: [
                %{
                  creature_id: pos_integer(),
                  spell: pos_integer(),
                  shares: [float()],
                  waves: [pos_integer()] | nil,
                  of_wave: pos_integer() | nil
                }
              ]
            }
            | nil,
          defend_starter: boolean(),
          defend_health: [float()] | nil,
          defend_mends_ms: pos_integer() | nil,
          lines: [
            %{
              on: :accept | :used | :start | :approach | {:wave | :cleared, non_neg_integer()} | :won,
              creature_id: pos_integer() | nil,
              text_id: pos_integer() | nil,
              message: pos_integer() | nil,
              panel: pos_integer() | nil,
              at_ms: non_neg_integer(),
              bubble: boolean(),
              talking_head: boolean()
            }
          ],
          poses: [
            %{
              creature_id: pos_integer(),
              spell: pos_integer(),
              rise_ms: non_neg_integer(),
              at_ms: non_neg_integer() | nil
            }
          ],
          walks: [
            %{
              creature_id: pos_integer(),
              at_ms: non_neg_integer(),
              to: {float(), float(), float()},
              look: {float(), float(), float()} | nil,
              speed: float(),
              back_ms: non_neg_integer()
            }
          ],
          leavers: [
            %{
              creature_id: pos_integer(),
              come: [{float(), float(), float()}],
              at: {float(), float(), float()},
              appear_ms: non_neg_integer(),
              body: pos_integer() | nil,
              body_within_m: float() | nil,
              emote: pos_integer() | nil,
              gait: pos_integer() | nil,
              faction: pos_integer() | nil,
              leave_ms: non_neg_integer(),
              path: [
                {float(), float(), float()}
                | %{to: {float(), float(), float()}, speed: float(), wait_ms: non_neg_integer()}
              ],
              speed: float() | nil,
              look: {float(), float(), float()} | nil,
              on: :start | :won,
              vanish: %{effects: [pos_integer()], ms: non_neg_integer()} | nil,
              casts: %{
                start: {pos_integer(), pos_integer()} | nil,
                won: pos_integer() | nil,
                lost: pos_integer() | nil,
                attackers: pos_integer() | nil
              },
              dies: boolean(),
              step: pos_integer() | nil
            }
          ],
          escape:
            %{
              creature_id: pos_integer(),
              objective_id: pos_integer(),
              leave_ms: non_neg_integer(),
              path: [{float(), float(), float()}],
              speed: float()
            }
            | nil,
          deliveries:
            %{
              creatures: [pos_integer()],
              lanes: [%{points: [{float(), float(), float()}], wait_ms: non_neg_integer()}],
              first_ms: non_neg_integer(),
              every_ms: pos_integer(),
              speed: float(),
              machine:
                %{
                  creature_id: pos_integer(),
                  display_info: pos_integer(),
                  yaw: float(),
                  comes: pos_integer(),
                  opens_ms: pos_integer(),
                  leaves: pos_integer(),
                  gone_ms: pos_integer()
                }
                | nil
            }
            | nil,
          props:
            %{
              creature_id: pos_integer(),
              places: [%{at: {float(), float(), float()}, turn: {float(), float(), float()}}],
              stand: non_neg_integer(),
              open: non_neg_integer() | nil,
              opens_ms: pos_integer() | nil,
              shuts_ms: non_neg_integer() | nil,
              gone_ms: non_neg_integer()
            }
            | nil,
          look:
            %{idle: non_neg_integer(), running: non_neg_integer(), ms: pos_integer() | nil} | nil,
          arrival: %{pos_integer() => pos_integer()},
          hidden: [pos_integer()],
          chatter: [
            %{
              creature_id: pos_integer(),
              text_ids: [pos_integer()],
              every_ms: {pos_integer(), pos_integer()}
            }
          ],
          cries: [
            %{
              on: :fight | :death | :kill,
              creature_ids: [pos_integer()],
              text_ids: [pos_integer()],
              chance: 0..100,
              distinct: boolean()
            }
          ],
          provenance: String.t(),
          basis: String.t()
        }

  @doc "Every quest holdout, by objective id."
  @spec all() :: [t()]
  def all, do: index().all

  @doc "The holdout of a QuestObjective (at its first place, where it has several), or the one known by an `t:id/0`; or nil."
  @spec get(term()) :: t() | nil
  def get(objective_id), do: Map.get(index().by_objective, objective_id)

  @doc "The unit a holdout starts with, used or talked to, or nil (the quest accepted or a step of it done starts it)."
  @spec starter(t()) :: pos_integer() | nil
  def starter(%{start: {how, creature_id}}) when how in [:use, :talk], do: creature_id
  def starter(_holdout), do: nil

  @doc "Does using or talking to this unit start a holdout of the QuestObjective, at any of its places?"
  @spec starts?(term(), pos_integer()) :: boolean()
  def starts?(objective_id, creature_id), do: MapSet.member?(index().starts, {objective_id, creature_id})

  @doc "Is this QuestObjective a holdout the server runs?"
  @spec holdout?(term()) :: boolean()
  def holdout?(objective_id), do: Map.has_key?(index().by_objective, objective_id)

  @doc """
  Is this QuestObjective a step that a holdout's victory alone does, though another step is the holdout: one of its
  `also_does` that names the event of a holdout of the quest too? "Light the Rations Flare" of "Supply Drop" (13539) names
  event 374, and lists the flares whose use starts the holdouts.
  """
  @spec shown?(term()) :: boolean()
  def shown?(objective_id), do: is_map_key(index().shown, objective_id)

  @doc "The holdout a QuestObjective is about: its own, or for a step that is `shown?/1` the one whose event it names; or nil."
  @spec about(term()) :: t() | nil
  def about(objective_id), do: get(objective_id) || get(Map.get(index().shown, objective_id))

  @doc "The holdouts in a world."
  @spec in_world(non_neg_integer()) :: [t()]
  def in_world(world_id), do: for(h <- all(), h.world == world_id, do: h)

  @doc "Every creature a quest holdout's players protect (its record's `defenders`)."
  @spec defenders() :: MapSet.t(pos_integer())
  def defenders, do: for(h <- all(), creature <- h.defend, into: MapSet.new(), do: creature)

  @doc "Every creature a quest holdout sends at the player."
  @spec attackers() :: MapSet.t(pos_integer())
  def attackers,
    do:
      for(
        h <- all(),
        %{spawns: spawns} <- h.waves,
        {creature, _n} <- spawns,
        into: MapSet.new(),
        do: creature
      )

  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        all = load()
        starts = for h <- all, unit = starter(h), into: MapSet.new(), do: {h.step_id, unit}
        index = %{all: all, by_objective: Map.new(all, &{&1.objective_id, &1}), shown: shown(all), starts: starts}
        # (nothing is kept while the client's tables are not loaded)
        if all != [], do: :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  # (the holdout whose event such a step names, by step)
  defp shown(all) do
    for h <- all,
        id <- Enum.flat_map(all, &if(&1.quest_id == h.quest_id, do: &1.also_does, else: [])),
        not Enum.any?(all, &(&1.objective_id == id)),
        {:ok, %{data: event}} <- [Store.get(:quest_objectives, id)],
        event == h.event,
        into: %{},
        do: {id, h.objective_id}
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"holdouts" => records}} <- Jason.decode(body) do
      records |> Enum.flat_map(&places/1) |> Enum.reject(&is_nil/1) |> Enum.sort_by(& &1.objective_id)
    else
      _ -> []
    end
  end

  defp through([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp through(nil), do: nil

  @doc """
  The plan of one record, a map as in `priv/data/designed_quest_holdouts.json`, or nil when the client's tables lack its
  step, event or marker (a test's own record).
  """
  @spec from_record(map()) :: t() | nil
  def from_record(record), do: holdout(record)

  # The plan of a record, and one for each other place of its step.
  defp places(r) do
    others =
      for {other, n} <- Enum.with_index(r["also_at"] || [], 2), plan = holdout(Map.merge(r, other)), do: %{plan | objective_id: {plan.step_id, n}}

    [holdout(r) | others]
  end

  # nil when the client's tables lack the step or its event, or the step has no marker and the record does not give
  # both `world` and `place`.
  defp holdout(%{"objective_id" => objective_id} = r) do
    with {:ok, objective} <- Store.get(:quest_objectives, objective_id),
         {:ok, event} <- Store.get(:path_soldier_events, r["event"] || objective.data),
         {:ok, marked_world, marked_place} <- marker(objective, r) do
      [x, y, z] = r["place"] || marked_place
      defenders = defenders(r["defenders"])

      if defenders.leave && (r["poses"] || r["walks"]),
        do:
          raise(
            ArgumentError,
            "defenders who run off, with poses or walks: #{inspect(objective_id)}"
          )

      %{
        objective_id: objective_id,
        step_id: objective_id,
        quest_id: r["quest_id"],
        name: r["name"],
        event: r["event"] || objective.data,
        type: event.pathSoldierEventType,
        initial_spawn_time: r["first_wave_ms"] || event.initialSpawnTime,
        max_time_between_waves: event.maxTimeBetweenWaves,
        max_event_time: event.maxEventTime,
        world: marked_world,
        position: {x / 1, y / 1, z / 1},
        at_marker?: r["place"] == nil,
        start: start(r["start"]),
        starter_goes?: r["start"]["goes"] == true,
        items: items(r["items"], event.pathSoldierEventType),
        also_does: r["also_does"] || [],
        flyover: flyover(r["flyover"]),
        start_after_ms: r["start"]["after_ms"] || 0,
        ring: r["ring"],
        clear_pause_ms: r["clear_pause_ms"],
        levels: levels(r["levels"]),
        waves: for({wave, i} <- Enum.with_index(r["waves"]), do: wave(wave, i, r["points"])),
        at_health: at_health(r["at_health"] || []),
        vigor?: r["vigor"] == true,
        loot?: r["loot"] != false,
        experience: experience(r["experience"], r["waves"]),
        through: through(r["through"]),
        defend: defenders.creatures,
        defend_at: defenders.at,
        defend_yaws: defenders.yaws,
        defend_cast: defenders.cast,
        defend_leave: defenders.leave,
        auras_off: r["auras_off"] || [],
        followers: followers(r["followers"]),
        yields:
          for(
            y <- r["yields"] || [],
            into: %{},
            do: {y["creature_id"], %{below_pct: y["below_pct"], lines: y["lines"]}}
          ),
        exit: r["exit"] && place(r["exit"]),
        friendly_faction: r["friendly_faction"],
        defend_arrive: defenders.arrive,
        defend_works: defenders.works,
        defend_attacked: defenders.attacked,
        defend_starter: defenders.starter,
        defend_health: defenders.health,
        defend_mends_ms: defenders.mends_ms,
        lines: Enum.map(r["lines"] || [], &line/1),
        poses: Enum.map(r["poses"] || [], &pose/1),
        walks: Enum.map(r["walks"] || [], &walk/1),
        leavers: Enum.map(r["leavers"] || [], &leaver/1),
        escape: escape(r["escape"]),
        deliveries: deliveries(r["deliveries"]),
        props: props(r["props"]),
        look: look(r["look"]),
        arrival: Map.new(r["arrival"] || [], fn [creature, spell] -> {creature, spell} end),
        hidden: r["hidden"] || [],
        chatter: Enum.map(r["chatter"] || [], &chatter/1),
        cries: Enum.map(r["cries"] || [], &cry/1),
        provenance: r["provenance"],
        basis: r["basis"]
      }
    else
      _ -> nil
    end
  end

  # The world and the place of the step's marker, its first or the record's `marker`; the record's own for a step without one.
  defp marker(objective, r) do
    row = if r["marker"] == 1, do: objective.worldLocationsIdIndicator01, else: objective.worldLocationsIdIndicator00

    case Store.get_world_location(row) do
      {:ok, m} -> {:ok, m.worldId, [m.position0, m.position1, m.position2]}
      _ when is_map_key(r, "world") and is_map_key(r, "place") -> {:ok, r["world"], r["place"]}
      _ -> nil
    end
  end

  defp wave(spawns, i, points) when is_list(spawns), do: wave(%{"spawns" => spawns}, i, points)

  defp wave(%{"spawns" => spawns} = wave, i, points) do
    %{
      wave: i,
      boss: wave["boss"] != nil,
      boss_creature: boss(wave["boss"], spawns),
      spawns: for([creature, count | _] <- spawns, do: {creature, count}),
      from: for([_creature, count | rest] <- spawns, _ <- 1..count//1, do: point(Enum.take(rest, 1), points)),
      one_of: for(name <- wave["one_of"] || [], do: point([name], points)),
      late_ms: for([_creature, count | rest] <- spawns, _ <- 1..count//1, do: Enum.at(rest, 1, 0)),
      delay_ms: wave["delay_ms"] || 0
    }
  end

  # (PathSoldierEventType StopTheThieves and StopTheThievesTimed)
  @thieves [7, 8]
  defp items(nil, _type), do: nil

  defp items(%{"creature_id" => creature_id, "at" => [_ | _] = at, "thieves" => [_ | _] = thieves, "carry" => carry} = i, type)
       when type in @thieves and is_integer(carry) do
    yaws = if i["yaws"], do: yaws(i["yaws"], length(at)), else: List.duplicate(0.0, length(at))

    %{
      creature_id: creature_id,
      places: for({place, yaw} <- Enum.zip(at, yaws), do: %{at: place(place), yaw: yaw}),
      thieves: thieves,
      carry: carry,
      exit: i["exit"] && place(i["exit"]),
      walks: i["walks"] == true
    }
  end

  defp items(i, type), do: raise(ArgumentError, "items: of a StopTheThieves event, with places, thieves and carry, #{type} #{inspect(i)}")

  defp flyover(nil), do: nil

  defp flyover(%{"creature_id" => creature_id, "spline" => spline, "speed" => speed}) when speed > 0,
    do: %{creature_id: creature_id, spline: spline, speed: speed / 1}

  defp boss(nil, _spawns), do: nil

  defp boss(creature, spawns) do
    unless Enum.any?(spawns, &(hd(&1) == creature)),
      do: raise(ArgumentError, "a wave's boss is one of its attackers, #{inspect(creature)}")

    creature
  end

  # Each attacker's spells, by its Creature2 id.
  defp at_health(list),
    do: Enum.group_by(list, &hd/1, fn [_creature, pct, spell] when pct > 0 and pct < 100 -> {pct, spell} end)

  defp point([], _points), do: nil
  defp point([names], points) when is_list(names), do: {:any, for(name <- names, do: point([name], points))}

  defp point([name], points) do
    case Map.fetch!(points, name) do
      [x, z] -> {x / 1, z / 1}
      [x, y, z] -> {x / 1, y / 1, z / 1}
    end
  end

  defp pose([creature, spell, rise_ms | at]),
    do: %{creature_id: creature, spell: spell, rise_ms: rise_ms, at_ms: List.first(at)}

  defp walk(w) do
    %{
      creature_id: w["creature_id"],
      at_ms: w["at_ms"],
      to: place(w["to"]),
      look: w["look"] && place(w["look"]),
      speed: w["speed"] / 1,
      back_ms: w["back_ms"]
    }
  end

  defp leaver(l) do
    if l["on"] != "start" and (is_map(l["come"]) or l["pose"] != nil),
      do:
        raise(
          ArgumentError,
          "leavers: a spline or a pose is for who is there from the start, #{inspect(l)}"
        )

    if is_map(l["come"]) and not (is_number(l["speed"]) and l["speed"] > 0),
      do: raise(ArgumentError, "leavers: a spline needs a speed above 0, #{inspect(l)}")

    %{
      creature_id: l["creature_id"],
      on: on(Map.put_new(l, "on", "won")),
      come: come(l["come"], l["at"]),
      come_spline: with(%{"spline" => id} <- l["come"], do: id) |> spline_id(),
      pose: l["pose"],
      at: place(l["at"]),
      appear_ms: l["appear_ms"] || 0,
      body: l["body"],
      body_within_m: l["body_within_m"] && l["body_within_m"] / 1,
      emote: l["emote"],
      gait: l["gait"],
      faction: l["faction"],
      leave_ms: l["leave_ms"],
      path: Enum.map(l["path"] || [], &leg(&1, l["speed"])),
      speed: l["speed"] && l["speed"] / 1,
      look: l["look"] && place(l["look"]),
      vanish: l["vanish"] && %{effects: l["vanish"]["effects"], ms: l["vanish"]["ms"]},
      casts: casts(l["casts"] || %{}),
      dies: l["dies"] == true,
      step: l["step"]
    }
  end

  defp escape(nil), do: nil

  defp escape(e) do
    %{
      creature_id: e["creature_id"],
      objective_id: e["objective_id"],
      leave_ms: e["leave_ms"],
      path: Enum.map(e["path"], &place/1),
      speed: e["speed"] / 1
    }
  end

  # (of the record's own attackers; an empty list: none of them gives any)
  defp experience(nil, _waves), do: nil

  defp experience(creatures, waves) do
    attackers =
      for wave <- waves, [creature | _] <- if(is_map(wave), do: wave["spawns"], else: wave), do: creature

    if is_list(creatures) and creatures -- Enum.uniq(attackers) == [],
      do: creatures,
      else: raise(ArgumentError, "experience: a list of the waves' own attackers, #{inspect(creatures)}")
  end

  # The points before `at`: those of the record, or the first of its spline.
  defp come(nil, _at), do: []
  defp come(%{"spline" => id}, at), do: [way_in(id, at)]
  defp come(points, _at), do: Enum.map(points, &place/1)

  defp spline_id(id) when is_integer(id), do: id
  defp spline_id(_points), do: nil

  # Where a unit that goes along a Spline2 row to `at` starts. The client goes from the row's second node to its last but one (the
  # outer two are control points, `BezgelorCore.Spline`), so `at` is the last but one.
  defp way_in(spline_id, at) do
    nodes =
      for n <- Store.get_spline_nodes(spline_id), do: {n.position0, n.position1, n.position2}

    {x, y, z} = place(at)

    case {Enum.at(nodes, 1), Enum.at(nodes, -2)} do
      {from, {ex, ey, ez}}
      when length(nodes) >= 4 and abs(ex - x) < 1 and abs(ey - y) < 1 and abs(ez - z) < 1 ->
        from

      {_from, last} ->
        raise ArgumentError,
              "Spline2 #{inspect(spline_id)} does not end at #{inspect(at)} but at #{inspect(last)}"
    end
  end

  defp casts(c) do
    start = with [spell, creature] <- c["start"], do: {spell, creature}
    %{start: start, won: c["won"], lost: c["lost"], attackers: c["attackers"]}
  end

  defp leg(%{"to" => to} = leg, speed),
    do: %{to: place(to), speed: (leg["speed"] || speed) / 1, wait_ms: leg["wait_ms"] || 0}

  defp leg(to, _speed), do: place(to)

  defp place([x, y, z]), do: {x / 1, y / 1, z / 1}

  defp followers(%{"of" => of, "as" => as} = f), do: %{of: of, as: as, aura: f["aura"]}
  defp followers(nil), do: nil

  defp deliveries(nil), do: nil

  defp deliveries(%{"creatures" => [_ | _], "splines" => [_ | _], "every_ms" => every, "speed" => speed} = d)
       when every > 0 and speed > 0 do
    %{
      creatures: d["creatures"],
      lanes: Enum.map(d["splines"], &lane/1),
      first_ms: d["first_ms"] || 0,
      every_ms: every,
      speed: speed / 1,
      machine: machine(d["machine"])
    }
  end

  defp machine(nil), do: nil

  defp machine(%{} = m) do
    %{
      creature_id: Map.fetch!(m, "creature_id"),
      display_info: Map.fetch!(m, "display_info"),
      yaw: (m["yaw"] || 0) / 1,
      comes: Map.fetch!(m, "comes"),
      opens_ms: Map.fetch!(m, "opens_ms"),
      leaves: Map.fetch!(m, "leaves"),
      gone_ms: Map.fetch!(m, "gone_ms")
    }
  end

  defp props(nil), do: nil

  defp props(%{"creature_id" => creature_id, "at" => [_ | _] = at, "turns" => turns, "gone_ms" => gone} = p)
       when length(at) == length(turns) do
    shuts = p["shuts_ms"]
    if shuts != nil and shuts > gone, do: raise(ArgumentError, "props: they shut before they are gone, #{inspect(p)}")
    if (p["open"] == nil) != (p["opens_ms"] == nil), do: raise(ArgumentError, "props: open with opens_ms, #{inspect(p)}")

    %{
      creature_id: creature_id,
      places: for({place, turn} <- Enum.zip(at, turns), do: %{at: place(place), turn: turn(turn)}),
      stand: p["stand"] || 3,
      open: p["open"],
      opens_ms: p["opens_ms"],
      shuts_ms: shuts,
      gone_ms: gone
    }
  end

  defp turn([_yaw, _pitch, _roll] = turn), do: turn |> Enum.map(&(&1 * :math.pi() / 180)) |> List.to_tuple()
  defp turn(yaw) when is_number(yaw), do: turn([yaw, 0, 0])

  # A Spline2 row's nodes up to the one with event 100, near the end of each row used here: we take the unit away there
  # (our reading; what the event means is not known).
  @gone_event 100
  defp lane(spline_id) do
    nodes = Store.get_spline_nodes(spline_id)

    if length(nodes) < 2,
      do: raise(ArgumentError, "deliveries: Spline2 #{inspect(spline_id)} has no way to go")

    way =
      case Enum.find_index(nodes, &(&1.event_id == @gone_event)) do
        nil -> nodes
        last -> Enum.take(nodes, last + 1)
      end

    %{
      points: for(n <- way, do: {n.position0, n.position1, n.position2}),
      wait_ms: round(1000 * hd(way).delay)
    }
  end

  defp look([idle, running]), do: look([idle, running, nil])
  defp look([idle, running, ms]), do: %{idle: idle, running: running, ms: ms}
  defp look(nil), do: nil

  # The unit it starts with is the one attacked.
  defp defenders(%{"starter" => true, "attacked" => %{}} = d) do
    if Enum.any?(~w(at creature_id creatures cast leave arrive works health), &is_map_key(d, &1)),
      do:
        raise(
          ArgumentError,
          "defenders: the starter has no place, spell or way of its own, #{inspect(d)}"
        )

    %{
      defenders(nil)
      | starter: true,
        attacked: attacked(d["attacked"], 1),
        mends_ms: mends_ms(d["mends_ms"])
    }
  end

  defp defenders(%{"at" => at} = d) do
    creatures = d["creatures"] || List.duplicate(d["creature_id"], length(at))

    unless length(creatures) == length(at) and Enum.all?(creatures, &is_integer/1),
      do: raise(ArgumentError, "defenders: one creature for each place, #{inspect(d)}")

    %{
      creatures: creatures,
      at: Enum.map(at, &place/1),
      yaws: d["yaws"] && yaws(d["yaws"], length(at)),
      cast: d["cast"] && %{spell: d["cast"]["spell"], after_ms: d["cast"]["after_ms"] || 0},
      leave: d["leave"] && leave(d["leave"], length(at)),
      arrive: d["arrive"] && arrive(d["arrive"], at),
      works: d["works"] && works(d["works"]),
      attacked: d["attacked"] && attacked(d["attacked"], length(at)),
      starter: false,
      health: d["health"] && health(d["health"], length(at)),
      mends_ms: mends_ms(d["mends_ms"])
    }
  end

  defp defenders(nil),
    do: %{
      creatures: [],
      at: [],
      yaws: nil,
      cast: nil,
      leave: nil,
      arrive: nil,
      works: nil,
      attacked: nil,
      starter: false,
      health: nil,
      mends_ms: nil
    }

  # (in degrees, as radians)
  defp yaws(yaws, places) when is_list(yaws) and length(yaws) == places,
    do: Enum.map(yaws, &(&1 * :math.pi() / 180))

  defp yaws(yaws, _places),
    do: raise(ArgumentError, "defenders' yaws: one for each place, #{inspect(yaws)}")

  defp health(share, places) when is_number(share),
    do: health(List.duplicate(share, places), places)

  defp health(shares, places) when is_list(shares) and length(shares) == places do
    unless Enum.all?(shares, &(is_number(&1) and &1 > 0 and &1 <= 1)),
      do: raise(ArgumentError, "defenders' health: shares above 0, at most 1, #{inspect(shares)}")

    Enum.map(shares, &(&1 / 1))
  end

  defp health(shares, _places),
    do:
      raise(
        ArgumentError,
        "defenders' health: one share, or one for each place, #{inspect(shares)}"
      )

  defp mends_ms(nil), do: nil
  defp mends_ms(ms) when is_integer(ms) and ms > 0, do: ms
  defp mends_ms(ms), do: raise(ArgumentError, "defenders' mends_ms: above 0, #{inspect(ms)}")

  defp arrive(%{"splines" => splines} = a, at) when length(splines) == length(at) do
    from =
      for {spline, place} <- Enum.zip(splines, at), do: spline |> way_in(place) |> Tuple.to_list()

    a
    |> Map.delete("splines")
    |> Map.put("from", from)
    |> arrive(at)
    |> Map.put(:splines, splines)
  end

  defp arrive(%{"from" => from, "speed" => speed} = a, at)
       when is_number(speed) and speed > 0 and length(from) == length(at) do
    look = a["look"]

    if look && length(look) != length(at),
      do: raise(ArgumentError, "defenders' arrive: one look for each place, #{inspect(a)}")

    %{
      from: Enum.map(from, &place/1),
      splines: nil,
      speed: speed / 1,
      look: look && Enum.map(look, &place/1),
      pose: a["pose"]
    }
  end

  defp arrive(a, _at),
    do:
      raise(
        ArgumentError,
        "defenders' arrive: a speed above 0 and one point for each place, #{inspect(a)}"
      )

  defp works(%{"emote" => emote, "back_ms" => back} = w)
       when is_integer(emote) and is_integer(back) and back > 0,
       do: %{emote: emote, after_ms: w["after_ms"] || 0, back_ms: back}

  defp works(w),
    do: raise(ArgumentError, "defenders' works: an emote and a back_ms above 0, #{inspect(w)}")

  defp attacked(%{"share" => share, "every_ms" => ms} = a, places)
       when is_number(share) and share > 0 and share <= 1 and is_integer(ms) and ms > 0 do
    texts = a["text_ids"]

    if texts && length(texts) != places,
      do:
        raise(
          ArgumentError,
          "defenders' attacked: one list of text_ids for each place, #{inspect(a)}"
        )

    target = a["target"]

    unless target == nil or (is_integer(target) and target in 1..max(places, 1)),
      do: raise(ArgumentError, "defenders' attacked: target is one of the places, #{inspect(a)}")

    %{
      share: share / 1,
      every_ms: ms,
      # (its index, as a unit's place is kept)
      target: target && target - 1,
      text_ids: texts,
      shares:
        Map.new(a["shares"] || %{}, fn {id, share} ->
          {String.to_integer(id), hit_share(share)}
        end),
      spells: Enum.map(a["spells"] || [], &attack_spell/1)
    }
  end

  defp attacked(a, _places),
    do: raise(ArgumentError, "defenders' attacked: a share (0 to 1) and every_ms, #{inspect(a)}")

  defp hit_share(share) when is_number(share) and share >= 0 and share <= 1, do: share / 1

  defp hit_share(share),
    do: raise(ArgumentError, "defenders' attacked: a share is 0 to 1, #{inspect(share)}")

  defp attack_spell(
         %{"creature_id" => creature, "spell" => spell, "shares" => [_ | _] = shares} = s
       )
       when is_integer(creature) and is_integer(spell) do
    of_wave = s["of_wave"]

    unless of_wave == nil or (is_integer(of_wave) and of_wave > 0),
      do: raise(ArgumentError, "defenders' attacked: a spell's of_wave is above 0, #{inspect(s)}")

    %{
      creature_id: creature,
      spell: spell,
      shares: Enum.map(shares, &hit_share/1),
      waves: s["waves"],
      of_wave: of_wave
    }
  end

  defp attack_spell(s),
    do:
      raise(
        ArgumentError,
        "defenders' attacked: a spell has a creature_id, a spell and shares, #{inspect(s)}"
      )

  defp leave(%{"speed" => speed} = l, places) when is_number(speed) and speed > 0 do
    case l do
      %{"to" => [x, y, z]} when is_number(x) and is_number(y) and is_number(z) ->
        %{after_ms: after_ms(l, places), speed: speed / 1, to: place([x, y, z]), distance: nil}

      %{"distance" => d} when is_number(d) ->
        %{after_ms: after_ms(l, places), speed: speed / 1, to: nil, distance: d / 1}

      _ ->
        raise ArgumentError, "defenders' leave: a `to` [x, y, z] or a `distance`, #{inspect(l)}"
    end
  end

  # (nowhere: they stand there until then)
  defp leave(%{"after_ms" => _} = l, places)
       when not is_map_key(l, "speed") and not is_map_key(l, "to") and
              not is_map_key(l, "distance"),
       do: %{after_ms: after_ms(l, places), speed: nil, to: nil, distance: nil}

  defp leave(l, _places),
    do: raise(ArgumentError, "defenders' leave: a speed above 0, #{inspect(l)}")

  # One for each place.
  defp after_ms(%{"after_ms" => [_ | _] = each}, places) when length(each) == places, do: each

  defp after_ms(%{"after_ms" => [_ | _]} = l, _places),
    do: raise(ArgumentError, "defenders' leave: one after_ms for each place, #{inspect(l)}")

  defp after_ms(l, places), do: List.duplicate(l["after_ms"] || 0, places)

  defp chatter(%{"creature_id" => creature_id, "text_ids" => texts, "every_ms" => [least, most]}),
    do: %{creature_id: creature_id, text_ids: texts, every_ms: {least, most}}

  defp cry(%{"on" => on, "creature_ids" => creatures, "text_ids" => texts, "chance" => chance} = c),
    do: %{on: moment(on), creature_ids: creatures, text_ids: texts, chance: chance, distinct: c["distinct"] == true}

  defp moment("fight"), do: :fight
  defp moment("death"), do: :death
  defp moment("kill"), do: :kill

  defp line(l) do
    %{
      on: on(l),
      creature_id: l["creature_id"],
      text_id: l["text_id"],
      message: l["message"],
      panel: l["panel"],
      at_ms: l["at_ms"],
      bubble: l["bubble"] == true,
      talking_head: l["talking_head"] == true
    }
  end

  defp on(%{"on" => "accept"}), do: :accept
  defp on(%{"on" => "used"}), do: :used
  defp on(%{"on" => "start"}), do: :start
  defp on(%{"on" => "approach"}), do: :approach
  defp on(%{"on" => "won"}), do: :won
  defp on(%{"on" => "wave", "wave" => wave}), do: {:wave, wave - 1}
  defp on(%{"on" => "cleared", "wave" => wave}), do: {:cleared, wave - 1}
  defp on(l) when not is_map_key(l, "on"), do: :start

  defp levels([lowest, highest]), do: {lowest, highest}
  defp levels(nil), do: nil

  defp start(%{"on" => "accept"}), do: :accept
  defp start(%{"on" => "use", "creature_id" => creature_id}), do: {:use, creature_id}
  defp start(%{"on" => "talk", "creature_id" => creature_id}), do: {:talk, creature_id}
  defp start(%{"on" => "step", "objective_id" => objective_id}), do: {:step, objective_id}
end
