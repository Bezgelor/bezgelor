defmodule BezgelorWorld.Zone.SpeedPads do
  @moduledoc """
  Hoverboard speed pads and holorings: the pad's boost, cast on a rider who
  crosses it.

  The pads are ordinary captured creatures (Creature2 73461 "Extra Booster -
  NPEU - Part 1 - Coralus" x31 in the New Player Experience, 71695 / 72038 /
  72039 in Deradune, 75868 on the Lifty course, the holoring 73416 x22 in the
  NPE, ...). None of them has an activate spell, and the client has no
  touch/collide message: retail detected the crossing on the server, as it did
  for the Eldan Teleporters (`docs/research/2026-10-14-exo-lab-teleporters.md`).
  The pad -> boost pairing is designed data
  (`apps/bezgelor_data/priv/data/speed_pads.json`, provenance `derived`; each
  record's basis is the shared tag in the pad's and the spell's names) and is
  described in docs/design/designed-values.md, "Speed pads".

  ## The rule

  A mounted player's movement update moves it from A to B; a pad fires when
  the segment A-B passes within the pad's radius of the pad's trigger centre,
  so a boosted board that crosses a 2 m pad in about 0.1 s still hits it
  (`crossed/3`). The trigger is a sphere. By default it is centred on the
  spawn point and its radius is the pad creature's model hit radius times its
  model scale (Creature2ModelInfo.hitRadius x Creature2.modelScale, as
  `BezgelorWorld.Spell.Unit` reads a creature; a creature with no model uses
  the unit default of 1.0, scaled). A record's `trigger` (`radius`,
  `center_height`, how far from the spawn point the centre is: along the unit's own
  axis, straight up for a Platform unit) overrides that
  where the generic model value is not the size the player sees: the
  holoring's model is a generic 1 m, its ring 17.6 m across.

  A mounted rider whose segment passes within 3 times a pad's radius
  without firing it logs a `[SpeedPad] ... near miss` debug line with the
  closest distance, the player's position after the move and the trigger's
  centre, once per `cooldown/1` per pad (`again_ms/1` for one that throws the player), so a client test can tune a radius
  (or place a miss) from the log.

  The pad's spell is cast by the rider on itself, at the pad's unit when the
  record says `targets_unit`, or at the unit a directed platform throws to (`jumps`): the boost spells target the
  caster (targetFlags 1: 82500, 88618, the holoring tiers) or the caster as
  primary target (targetFlags 2: 85424's MountSpeedMultiplier row), so the
  rider is the caster of the pad's own spell. It goes through the ordinary
  cast path, and the spell's UnitPropertyModifier on MountSpeedMultiplier
  (191) reaches the client as the usual property update
  (`Zone.Instance.send_modified_property/3`). The holoring's tier proxy
  (85483) casts the highest Power Boost tier whose prerequisite the rider
  meets, as the spell data says.

  **Jump pads.** The ramps of the courses (kind "jump_pad") are units with no body
  (captured as NonPlayer): a rider is meant to be launched, not to drive up them. The pad casts the
  jump of its apex, and the rider's client makes the jump from the ForcedMove row in ServerSpellGo
  (`BezgelorWorld.Spell.SupportEffects`).

  **Waterspouts.** The Celestion waterspouts (records of kind "waterspout") are `on_foot`: any player who crosses one is launched by a jump spell of the existing
  pad kind (82854, a 100 m arc, for the Big Waterspout 34306 and for 33102), cast on the rider as a jump pad's is, so the
  spell's self-target kind 11 row is the jump. The telegraph trampoline of the spout (38247, 36349) is not used:
  its telegraph flags exclude the caster. A record with `activates: true` also has its launch counted as the
  activation of its unit for the quest log: `moved/7`'s `launched` callback runs after the cast
  (`Zone.Instance.launched_by_spout/3`, through `use_unit/3`, so the unit must be in the rider's view). The
  Big Waterspout 34306 has it, its TargetGroup being the only one 7028's step 13659 names, and so do the Eldan
  Power Sources of If It Ain't Broke, Break It (below). The re-trigger cooldown
  of a spout is that of every pad that throws the player (`cooldown/1`, `again_ms/1`).

  **Trampolines.** The jump pads of the Explorer vista A View of Thayd (53187, 53189, 53190) and the
  Airbooms of Explosive Ascent (39097), and the jump pads aboard the crashed ships of Western Grimvault (38965 and
  its kin), records of kind "trampoline", launch any player who steps on
  one with the spell of their record. They work whether or not the Maintenance Platform Control
  (61394) beside the first was used (designed-values.md, "The vista and challenge trampolines").
  So do the Primal Air Vortices of the Bloodtalon Perch in Deradune (25225), whose spell (31082) aims
  at the units in its circle: the rider is the one in it (`Spell.Caster`, "The Primal Air Vortices").
  None of them launches a player who is still on the loading screen (`Zone.Arrival`) or whom a taxi or a
  vehicle carries, whose ride moves them.

  **Mushrooms.** The Airshrooms of Wilderrun (28047, 28417) and the Jumpshrooms (37703, 37681, 51462, 70184) are one
  mushroom (display 26872): a player who lands on the middle of the cap is thrown up by the spell of the mushroom's own
  tag, one who stands on its rim is not. The step of Gotta Bounce (6385, 8027) names the Airshroom's spell and is
  done by the launch (`Quest.ObjectiveRules.launch_step?/2`), not by a press.

  **Directed platforms.** Eight jump platforms of the Exanite Resonance Tower (Explorer vista 3239, Grim Perspective:
  56907) throw a player towards a place: their spell (63395) flies its caster to the cast's target (ForcedMove kind
  15), an Invisible Jumping Target (49666) that hangs over the far side. The record names it (`jump_target_id`,
  `jumps`: from which platform to which place). The tower's first platform (56909) is a trampoline. The hoverboard
  ramp at Falkrin Dam (71910) throws its rider in the same way, to its own target (71911) on top of the dam (82857, kind 9).

  **Leap runes.** The eight Torine Leap Runes of Surf's Way Up (7028; Creature2 34260, kind "leap_rune")
  throw any player who steps on one from island to island. The quest has two leaps of its own
  (38226 and 38175, ForcedMove kind 14: the client flies the player along its own running direction), so
  a record may name another spell for some of its units by place (`spells_at`): the two runes that point
  at an island 200 m away take the longer one.

  **On foot.** A pad whose record says `on_foot: true` fires for a player who is not mounted too:
  the Loftite Crystals of Algoroc's Loftite Cliffs (Creature2 13120), which give the cliffs' jump
  buff (Spell4 29931, JumpHeight) to a player who jumps through one (a guess, see the record's
  basis), and the Eldan Power Sources of the Skywind Ruins in Galeras (23739, 23741, 23742), the
  "Eldan Power Converters" of If It Ain't Broke, Break It (4908), which give the quest's jump boost
  (27050) and do its step 7140. Every other pad needs a mount.

  **Taken by jumping through it.** The Flying Whimfibers of Out on a Whim (5183; Creature2 20791, 20870,
  20875) give the quest's own jump boost (28651) on foot too. A `trigger` with a `height` is the column of a
  pass-through unit (`BezgelorWorld.Zone.PassThrough`) instead of a sphere: a fiber gives its boost wherever it
  is collected.

  **Only for some players.** A record's `prerequisite_id` is a Prerequisite the player must meet
  for the pad to fire. The Holorings of the race Resonance Runner (Creature2 56509, challenge 1079)
  carry the race's own, 26261: shown to a racer, they boost a racer. Each adds a stack of Spell4 63132
  (4 s, up to five).

  A pad fires at most once per `cooldown/1` per player (one that throws the player again after `again_ms/1` for whoever
  comes back onto it), so one crossing casts
  once (a player who stops on a pad doesn't get a cast per movement packet).

  ## Touch pickups

  Records with `on_foot` fire for any player who touches them, mounted or not
  (designed, docs/design/designed-values.md, "Speed pads"):

    * the Speed Boost critters (Creature2 62476, the small burning figures of
      the Northern Wilds Landing Site, Levian Bay and Blighthaven, 84 spawns):
      retail gave each its aura (72260, castMethod Aura, never ending), which
      proxies the boost (72259, MoveSpeedMultiplier x2.0 for 5 s) on one unit
      per execution; nothing in the client tables links the creature to the
      aura, so the touch is detected here. They walk patrol paths (`moving`):
      the trigger is the creature's current position. A critter that boosted a
      player leaves (`despawn`, as its despawn spell 72261, a DespawnUnit on
      the caster, does) and comes back after its
      spawn's respawn time (300 s);
    * the Explorer path's trail markers (47945 Trailblazing, 49872 Skyblazing,
      60274 Cloudblazing, 54101 a Grimvault special node): each casts the spell
      of its own internal name, for an Explorer (`path` "explorer"). The
      Trailblazing flags have a script that gives the same spell and takes the
      flag out of the Explorer's view (`Scripts.ExplorerTrailblazing`), so their
      record says `given_by_script`: a crossing touches the script
      (`ScriptHooks.touched/4`) and casts nothing itself. With both casting, one
      run over a flag gave two stacks (#1314);
    * the Fireflies of Nature's Nightlight (30974, quest 6680): a player who jumps through a swarm
      casts Firefly Flourish (35740) at it (`targets_unit`). The spell's own rows give the player 15 s
      of JumpHeight and MoveSpeedMultiplier (not a hoverboard rider, prerequisite 38811) and take the swarm away 250 ms later (DespawnUnit on the
      target); `activates` counts the swarm for the quest and for the challenge Chasing Fireflies (493);
    * the Pure Loftite Crystals of Shardspire Canyon (35884, A Purer Form 7434 and Upstairs Management 7432):
      a crystal gives the high jump of its own spell (39926, 30 s), counts, breaks and goes, quest or no quest.
      Its touch also rings the call that offers 7434 (`call_id`, `BezgelorWorld.Quest.Communicator`).

  A unit that both counts and goes (`activates` and `despawn`) is a thing to pick up, not a creature
  (`pickup?/1`): it cannot be attacked and is sent at its captured height (`Zone.SceneProps.mark/2`).
  """

  require Logger

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Spell.{Prerequisite, Unit}
  alias BezgelorWorld.Zone.{Arrival, Creatures, Discoveries, PassThrough, PlayerChallenges}

  # The shortest interval between two casts of one pad on one player, for a
  # spell whose own effects name no duration (the holoring's tier proxy).
  @default_cooldown_ms 1_000
  # The same for a spell that throws the player: longer than a slow zone takes to read the steps of one landing (steps up
  # to 2.1 s apart were seen), as the effects of three such spells last.
  @thrown_cooldown_ms 4_000
  # And for a player who comes back onto such a pad from outside: longer than that too, and shorter than the shortest way
  # back down (3.2 s, the 10 m arc of 52236 at half gravity).
  @thrown_again_ms 2_500
  # A segment within this many radii of a pad, not firing it, is a near miss.
  @near_miss_factor 3
  # The side (m) of the squares the standing pads are kept in (`install/2`), and the margin added to a
  # near miss's reach when picking squares.
  @square 32.0
  @square_margin 1.0
  # How far (m, on each axis) a pad may stand from the place a `spells_at` entry names.
  @same_place 2.0

  @type pad :: %{
          guid: non_neg_integer(),
          creature_id: non_neg_integer(),
          spell4_id: non_neg_integer(),
          position: {float(), float(), float()},
          radius: float(),
          cooldown_ms: non_neg_integer(),
          again_ms: non_neg_integer(),
          kind: String.t() | nil,
          on_foot: boolean(),
          moving: boolean(),
          despawn: boolean(),
          path: String.t() | nil,
          prerequisite_id: non_neg_integer() | nil,
          center_height: float(),
          height: float() | nil,
          activates: boolean(),
          call_id: non_neg_integer() | nil,
          targets_unit: boolean(),
          jump_to: non_neg_integer() | nil,
          given_by_script: boolean()
        }

  @doc """
  The live pads of a zone's creatures: one entry per spawned pad creature, with
  its guid, spell, position and radius. Empty when the zone has none.
  """
  @spec index(Creatures.t()) :: [pad()]
  def index(%Creatures{} = creatures) do
    units = Creatures.list(creatures)
    for creature <- units, pad = pad_of(creature), aimed = aimed(pad, units), do: aimed
  end

  # The jumps table gives each directed platform's landing point to the nearest tenth
  # of a metre. A neighbouring target can be only 1.1 m away. If the matching unit is
  # missing, leave the platform out of the index instead of aiming at the rider.
  defp aimed(%{creature_id: creature_id, position: {x, _, z}} = pad, units) do
    case record(creature_id) do
      %{jump_target_id: target_id, jumps: jumps} ->
        with %{to: to} <- Enum.find(jumps, &(abs(&1.x - x) <= @same_place and abs(&1.z - z) <= @same_place)),
             %{entity: target} <- Enum.find(units, &landing?(&1.entity, target_id, to)) do
          %{pad | jump_to: target.guid}
        end

      _ ->
        pad
    end
  end

  defp landing?(%{creature_id: id, position: {x, y, z}}, id, [tx, ty, tz]),
    do: round(x * 10) == round(tx * 10) and round(y * 10) == round(ty * 10) and round(z * 10) == round(tz * 10)

  defp landing?(_entity, _id, _to), do: false

  @doc """
  `state` with the zone's pads: the list (`:speed_pads`, `index/1`) and, for `near/3`, the standing
  ones by the #{trunc(@square)} m square of the ground they stand in (`:speed_pad_grid`). Both are set
  together, so that the squares never describe another list.
  """
  @spec install(map(), [pad()]) :: map()
  def install(state, pads),
    do: Map.merge(state, %{speed_pads: pads, speed_pad_grid: grid(pads)})

  defp grid(pads) do
    {moving, standing} =
      pads
      |> Enum.with_index()
      |> Enum.split_with(fn {pad, _order} -> Map.get(pad, :moving, false) end)

    widest = Enum.reduce(standing, 0.0, fn {pad, _}, widest -> max(widest, pad.radius) end)

    %{
      moving: moving,
      squares:
        Enum.group_by(standing, fn {%{position: {x, _, z}}, _} -> {square(x), square(z)} end),
      # How far from a segment a pad can matter at all (a near miss of the widest pad).
      reach: @near_miss_factor * widest + @square_margin
    }
  end

  defp square(v), do: floor(v / @square)

  @doc """
  The pads a move from `from` to `to` can cross or nearly miss, in the order of the zone's list: the
  standing ones of the squares about the segment, and every moving one (it is not where its list
  entry says).
  """
  @spec near(map(), tuple(), tuple()) :: [pad()]
  def near(%{speed_pad_grid: %{} = grid}, {x1, _, z1}, {x2, _, z2}) do
    %{moving: moving, squares: squares, reach: reach} = grid
    xs = square(min(x1, x2) - reach)..square(max(x1, x2) + reach)//1
    zs = square(min(z1, z2) - reach)..square(max(z1, z2) + reach)//1

    standing =
      if Range.size(xs) * Range.size(zs) > map_size(squares) do
        # A move across much of the map: fewer squares hold pads than the segment's box covers.
        for {_square, entries} <- squares, entry <- entries, do: entry
      else
        for x <- xs, z <- zs, entry <- Map.get(squares, {x, z}, []), do: entry
      end

    case standing do
      [] -> Enum.map(moving, &elem(&1, 0))
      _ -> (standing ++ moving) |> List.keysort(1) |> Enum.map(&elem(&1, 0))
    end
  end

  def near(state, _from, _to), do: Map.get(state, :speed_pads, [])

  @doc "The boost record of pad creature `creature_id` (the designed data), or nil."
  @spec record(non_neg_integer()) :: map() | nil
  def record(creature_id) do
    case Store.get_speed_pad(creature_id) do
      {:ok, pad} -> pad
      :error -> nil
    end
  end

  @doc "Is `creature_id` a unit a player takes by touching it: its record both counts it and removes it?"
  @spec pickup?(non_neg_integer()) :: boolean()
  def pickup?(creature_id), do: match?(%{activates: true, despawn: true}, record(creature_id))

  @doc "The communicator calls (CommunicatorMessages ids) that the touch of a unit rings (`call_id`)."
  @spec calls() :: [non_neg_integer()]
  def calls, do: for(%{call_id: id} <- Store.list_speed_pads(), is_integer(id), do: id)

  @doc "Is `spell4_id` the spell of some pad's record (`spells_at` included)?"
  @spec pad_spell?(non_neg_integer() | nil) :: boolean()
  def pad_spell?(spell4_id) do
    Enum.any?(Store.list_speed_pads(), fn record ->
      record.spell4_id == spell4_id or
        Enum.any?(Map.get(record, :spells_at, []), &(&1.spell4_id == spell4_id))
    end)
  end

  @doc "The pad creatures whose record names `spell4_id` as their spell."
  @spec pads_of(non_neg_integer()) :: [non_neg_integer()]
  def pads_of(spell4_id),
    do: for(%{spell4_id: ^spell4_id, creature_id: id} <- Store.list_speed_pads(), do: id)

  @doc """
  The spell the pad of `record` standing at `position` casts: that of the `spells_at` entry within
  #{trunc(@same_place)} m of it on the ground, else the record's own.
  """
  @spec spell_at(map(), tuple()) :: non_neg_integer() | nil
  def spell_at(record, {x, _y, z}) do
    here =
      Enum.find(Map.get(record, :spells_at, []), fn at ->
        abs(at.x - x) <= @same_place and abs(at.z - z) <= @same_place
      end)

    (here || record)[:spell4_id] || record[:spell4Id]
  end

  @doc """
  The trigger radius of pad creature `creature_id`: its record's
  `trigger.radius` when the record names one, else its model hit radius times
  its model scale, or `1.0` (the unit default) scaled when the creature names
  no model.
  """
  @spec radius(non_neg_integer()) :: float()
  def radius(creature_id) do
    case trigger(creature_id, :radius) do
      radius when is_number(radius) and radius > 0 -> radius / 1
      _ -> model_radius(creature_id)
    end
  end

  @doc """
  How far from the spawn point the trigger sphere of pad creature
  `creature_id` is centred (`pad_position/2` has the direction): its record's
  `trigger.center_height`, else 0.0.
  """
  @spec center_height(non_neg_integer()) :: float()
  def center_height(creature_id) do
    case trigger(creature_id, :center_height) do
      height when is_number(height) -> height / 1
      _ -> 0.0
    end
  end

  @doc """
  How far above and below its centre the trigger of pad creature `creature_id` reaches when it is a column
  (its record's `trigger.height`); nil for a sphere.
  """
  @spec height(non_neg_integer()) :: float() | nil
  def height(creature_id) do
    case trigger(creature_id, :height) do
      height when is_number(height) and height > 0 -> height / 1
      _ -> nil
    end
  end

  defp trigger(creature_id, key) do
    case record(creature_id) do
      %{trigger: %{} = trigger} -> Map.get(trigger, key)
      _ -> nil
    end
  end

  # The unit's hit radius (BezgelorWorld.Spell.Unit.hit_radius/1), the one rule for every creature.
  defp model_radius(creature_id), do: Unit.hit_radius(creature_id)

  @doc """
  The shortest interval between two casts of the pad's spell on one player: for a
  boost, the longest Spell4Effects duration the spell puts on the rider, at least
  `#{@default_cooldown_ms}` ms. A boost that lasts 3 s can't be stacked by
  stopping on its pad; the holoring's tier proxy has no duration of its own, so
  a rider who crosses it again after the tiers' 6 s can raise the tier. For a spell that throws the player
  (`jump?/1`) it is at least `#{@thrown_cooldown_ms}` ms.
  """
  @spec cooldown(non_neg_integer()) :: non_neg_integer()
  def cooldown(spell4_id) do
    effects = Store.get_spell4_effects(spell4_id)
    least = if Enum.any?(effects, &jump?/1), do: @thrown_cooldown_ms, else: @default_cooldown_ms

    effects
    |> Enum.map(&(Map.get(&1, :durationTime) || 0))
    |> Enum.max(fn -> 0 end)
    |> max(least)
  end

  @doc """
  The shortest interval between two casts for a player who comes back onto the pad from outside its trigger. A pad whose
  spell throws the player (`jump?/1`) has a shorter one, #{@thrown_again_ms} ms: whoever falls back on it is thrown again. In a retail recording
  an Airshroom launches the same player twice within 5.6 s, while the first launch's 7 s of low gravity still run
  (docs/design/designed-values.md, "Airshrooms and Jumpshrooms"). One who has not left the trigger waits `cooldown/1`:
  the steps of one landing, read late by a slow zone, are one launch. Every other pad's is `cooldown/1`, except that of
  a pad whose spell a script casts (`given_by_script`, the Trailblazing flags): #{@default_cooldown_ms} ms, as each run through it counts.
  """
  @spec again_ms(non_neg_integer()) :: non_neg_integer()
  def again_ms(spell4_id) do
    if spell4_id |> Store.get_spell4_effects() |> Enum.any?(&jump?/1),
      do: @thrown_again_ms,
      else: cooldown(spell4_id)
  end

  # A ForcedMove row that sends the player up an arc (`Spell.SupportEffects`: kind 11 along its facing, 14 along
  # its way, 9 and 15 to a unit).
  @forced_move 3
  @arcs [9, 11, 14, 15]
  defp jump?(effect),
    do: Map.get(effect, :effectType) == @forced_move and Map.get(effect, :dataBits00) in @arcs

  @doc """
  The pads the segment from `from` to `to` passes within their radius of
  (3D distance from the point to the segment; `to` alone counts too, so a move
  of length 0 on a pad still fires).
  """
  @spec crossed([pad()], tuple(), tuple()) :: [pad()]
  def crossed(pads, from, to), do: pads |> measure(from, to) |> within_radius()

  @doc """
  The pads the segment from `from` to `to` passes near without crossing:
  `{pad, closest distance}` for each pad farther than its radius and within
  #{@near_miss_factor} times it.
  """
  @spec near_misses([pad()], tuple(), tuple()) :: [{pad(), float()}]
  def near_misses(pads, from, to), do: pads |> measure(from, to) |> nearly()

  @doc "Did the movement cross the same trigger sphere used for a stationary speed pad?"
  @spec crossed_sphere?(tuple(), tuple(), tuple(), float()) :: boolean()
  def crossed_sphere?(from, to, position, radius),
    do: segment_distance(from, to, position) <= radius

  # Each pad's distance from the segment, worked out once for both rules.
  defp measure(pads, from, to), do: Enum.map(pads, &{&1, pad_distance(&1, from, to)})

  # A column is crossed at the distance 0; one that is not is never nearer than its radius, so that a move over
  # or under it is a near miss at most.
  defp pad_distance(%{height: height, radius: radius, position: position}, from, to)
       when is_number(height) do
    if PassThrough.crossed?(from, to, position, radius, height),
      do: 0.0,
      else: max(segment_distance(from, to, position), radius + 0.01)
  end

  defp pad_distance(pad, from, to), do: segment_distance(from, to, pad.position)

  defp within_radius(measured),
    do: for({pad, distance} <- measured, distance <= pad.radius, do: pad)

  defp nearly(measured) do
    for {pad, distance} <- measured,
        distance > pad.radius and distance <= @near_miss_factor * pad.radius,
        do: {pad, distance}
  end

  @doc """
  Player `guid` moved from `from` to `to`: each live pad the segment crosses
  casts its spell (`cast.(state, spell4_id, target_guid)`: at the player, or at the
  pad's unit for a `targets_unit` record), at most once per `cooldown/1` per pad (`again_ms/1` for whoever comes from outside the trigger). The pads it fired and their cooldowns are kept in the
  player's info (`:speed_pads`, `%{pad_guid => until}`), and dropped when the
  player leaves it with the rest of its zone state. A live pad the segment
  passes near without crossing logs a near-miss debug line, rate-limited the
  same way (`:speed_pad_near_misses`).

  A hoverboard pad fires for a mounted player, a touch pickup (`on_foot`) for
  any player, an Explorer's marker (`path` "explorer") for an Explorer only. A
  moving pad is where its creature is now; one that leaves after use (`despawn`)
  is despawned by `despawn.(state, pad_guid)` after its cast. One whose script gives
  the boost (`given_by_script`) casts nothing: `touched.(state, pad)` tells the script.
  """
  @spec moved(
          map(),
          non_neg_integer(),
          tuple(),
          tuple(),
          (map(), non_neg_integer(), non_neg_integer() -> map()),
          (map(), non_neg_integer() -> map()),
          (map(), pad() -> map()),
          (map(), pad() -> map())
        ) :: map()
  def moved(
        state,
        guid,
        from,
        to,
        cast,
        despawn \\ fn state, _pad_guid -> state end,
        launched \\ fn state, _pad -> state end,
        touched \\ fn state, _pad -> state end
      ) do
    case state.player_info[guid] do
      # Carried here by a teleport (`arrived/2`): the straight line from where it was is not a path it took.
      %{speed_pad_arrived: true} = info ->
        state = put_in(state.player_info[guid], Map.delete(info, :speed_pad_arrived))
        check_move(state, guid, to, to, {cast, despawn, launched, touched})

      _ ->
        check_move(state, guid, from, to, {cast, despawn, launched, touched})
    end
  end

  @doc """
  Player `guid` was carried within the zone (an in-world teleport): its next move (the arrival) is
  checked at the place it lands only, not along the straight line from where it stood, which could cross
  a pad anywhere between the two (round 11: a teleport in Celestion logged a near miss on a Jumpshroom
  it passed over).
  """
  @spec arrived(map(), non_neg_integer()) :: map()
  def arrived(state, guid) do
    case state.player_info[guid] do
      %{} = info -> put_in(state.player_info[guid], Map.put(info, :speed_pad_arrived, true))
      _ -> state
    end
  end

  @doc "The arrival's move is done (or there was none): the mark `arrived/2` set goes."
  @spec landed(map(), non_neg_integer()) :: map()
  def landed(state, guid) do
    case state.player_info[guid] do
      %{speed_pad_arrived: _} = info ->
        put_in(state.player_info[guid], Map.delete(info, :speed_pad_arrived))

      _ ->
        state
    end
  end

  defp check_move(state, guid, from, to, effects) do
    with [_ | _] = pads <- near(state, from, to),
         %{ghost: nil} = info <- Map.get(state.player_info, guid),
         now = System.monotonic_time(:millisecond),
         [_ | _] = pads <- for_player(state, guid, pads, info, now) do
      measured = measure(pads, from, to)
      state = log_near_misses(state, guid, info, nearly(measured), to, now)
      info = state.player_info[guid]

      fired =
        measured
        |> within_radius()
        |> Enum.filter(&live?(state, &1))
        |> due(info, :speed_pads, now, from)

      if fired == [], do: state, else: fire(state, guid, info, fired, effects)
    else
      _ -> state
    end
  end

  @doc """
  Whether the pad may fire now. A pad whose record says `script_opened` fires only while a running
  script opens it (`ScriptHooks.pad_open?/2`, closed with none running); every other pad is open.
  """
  @spec open?(map(), map()) :: boolean()
  def open?(state, %{script_opened: true} = pad),
    do: BezgelorWorld.Zone.ScriptHooks.pad_open?(state, pad.creature_id)

  def open?(_state, _pad), do: true

  # The pads that fire for this player, each where it is now: a hoverboard pad or holoring for a
  # mounted rider, a touch pickup for anyone, an Explorer's marker for an Explorer.
  defp for_player(state, guid, pads, info, now) do
    for pad <- pads,
        Map.get(pad, :on_foot, false) or Map.get(info, :mount) != nil,
        open?(state, pad),
        launches?(pad, info),
        path_matches?(Map.get(pad, :path), info),
        meets?(Map.get(pad, :prerequisite_id), state, guid, info),
        located = located(state, pad, now),
        located != nil,
        do: located
  end

  @doc """
  May `pad` fire for the player of `info`, by where they are: a trampoline launches neither one who is still
  arriving nor one whom a taxi or a vehicle carries. Every other kind fires as before.
  """
  @spec launches?(map(), map()) :: boolean()
  def launches?(%{kind: "trampoline"}, info) do
    not Arrival.arriving?(info) and Map.get(info, :taxi) == nil and
      Map.get(info, :vehicle) == nil
  end

  def launches?(_pad, _info), do: true

  # The record's `prerequisite_id`, read from the player's quests and challenges.
  defp meets?(nil, _state, _guid, _info), do: true

  defp meets?(id, state, guid, info) do
    unit = Map.put(PlayerChallenges.unit_view(state, guid), :quests, Map.get(info, :quests) || QuestLog.new())
    Prerequisite.met?(id, unit)
  end

  defp path_matches?(nil, _info), do: true

  defp path_matches?("explorer", info) do
    case Map.get(info, :path) do
      %{active: active} -> Discoveries.explorer?(active)
      _ -> false
    end
  end

  defp path_matches?(_path, _info), do: false

  # A moving pad (a critter on its patrol) is at its creature's current position, raised by its
  # centre height; nil while the creature is dead, despawned or gone. A pad that stays put is at
  # its index entry's position.
  defp located(state, %{moving: true} = pad, now) do
    case Creatures.get(state.zone_creatures, pad.guid, now) do
      nil ->
        nil

      creature ->
        if AI.dead?(creature.ai) or Map.get(creature, :despawned, false) do
          nil
        else
          {x, y, z} = creature.entity.position
          %{pad | position: {x, y + Map.get(pad, :center_height, 0.0), z}}
        end
    end
  end

  defp located(_state, pad, _now), do: pad

  defp fire(state, guid, info, fired, {cast, despawn, launched, touched}) do
    fired_pads = Enum.map(fired, & &1.pad)

    Logger.debug(
      "[SpeedPad] #{guid} crosses #{Enum.map_join(fired_pads, ", ", & &1.creature_id)} " <>
        "in world #{state.zone_id}"
    )

    :telemetry.execute([:bezgelor, :speed_pad, :crossed], %{count: length(fired_pads)}, %{
      creature_ids: Enum.map(fired_pads, & &1.creature_id),
      spell4_ids: Enum.map(fired_pads, & &1.spell4_id),
      world_id: state.zone_id
    })

    state = put_in(state.player_info[guid], remember(info, :speed_pads, fired))

    Enum.reduce(fired_pads, state, fn pad, state ->
      state =
        if Map.get(pad, :given_by_script, false) do
          touched.(state, pad)
        else
          target = Map.get(pad, :jump_to) || if(Map.get(pad, :targets_unit, false), do: pad.guid, else: guid)
          cast.(state, pad.spell4_id, target)
        end

      state = if Map.get(pad, :despawn, false), do: despawn.(state, pad.guid), else: state
      if Map.get(pad, :activates, false), do: launched.(state, pad), else: state
    end)
  end

  # A debug line for each live pad the rider passed near without firing, at
  # most once per the pad's cooldown per player.
  defp log_near_misses(state, guid, info, nearly, to, now) do
    near = for {pad, distance} <- nearly, live?(state, pad), do: {pad, distance}

    distances = Map.new(near, fn {pad, distance} -> {pad.guid, distance} end)

    case near |> Enum.map(&elem(&1, 0)) |> due(info, :speed_pad_near_misses, now, to) do
      [] ->
        state

      logged ->
        for %{pad: pad} <- logged do
          Logger.debug(
            "[SpeedPad] #{guid} near miss #{pad.creature_id} at " <>
              "#{Float.round(distances[pad.guid] / 1, 2)} m (radius #{pad.radius}) " <>
              "in world #{state.zone_id}: player at #{point(to)}, trigger at #{point(pad.position)}"
          )
        end

        put_in(state.player_info[guid], remember(info, :speed_pad_near_misses, logged))
    end
  end

  defp point({x, y, z}),
    do: "(#{Float.round(x / 1, 1)}, #{Float.round(y / 1, 1)}, #{Float.round(z / 1, 1)})"

  defp remember(info, key, entries) do
    Map.put(
      info,
      key,
      Enum.reduce(entries, Map.get(info, key, %{}), fn %{pad: pad, until: until}, acc ->
        Map.put(acc, pad.guid, until)
      end)
    )
  end

  defp live?(state, pad) do
    now = System.monotonic_time(:millisecond)
    target = Map.get(pad, :jump_to)
    live_unit?(state, pad.guid, now) and (is_nil(target) or live_unit?(state, target, now))
  end

  defp live_unit?(state, guid, now) do
    case Creatures.get(state.zone_creatures, guid, now) do
      nil -> false
      creature -> not AI.dead?(creature.ai) and not Map.get(creature, :despawned, false)
    end
  end

  # Pads not on cooldown (in the player's info under `key`) for this player,
  # with when each may fire again. One who comes from outside the trigger waits the shorter `again_ms/1`.
  defp due(pads, info, key, now, from) do
    cooldowns = Map.get(info, key, %{})

    for pad <- pads, waited?(Map.get(cooldowns, pad.guid), pad, now, from), do: %{pad: pad, until: now + pad.cooldown_ms}
  end

  defp waited?(until, pad, now, from) when is_integer(until), do: until - saved_ms(pad, from) <= now
  defp waited?(_never, _pad, _now, _from), do: true

  # What a player who comes from outside the trigger need not wait of the pad's cooldown.
  defp saved_ms(pad, from) do
    if distance(from, pad.position) > pad.radius,
      do: pad.cooldown_ms - Map.get(pad, :again_ms, pad.cooldown_ms),
      else: 0
  end

  defp pad_of(creature) do
    creature_id = creature.entity.creature_id

    with record when record != nil <- record(creature_id) do
      height = center_height(creature_id)
      position = pad_position(creature, height)
      spell4_id = spell_at(record, position)
      given_by_script = Map.get(record, :given_by_script) == true

      %{
        guid: creature.entity.guid,
        creature_id: creature_id,
        spell4_id: spell4_id,
        position: position,
        radius: radius(creature_id),
        cooldown_ms: cooldown(spell4_id),
        # (the script knows when a new run begins, so it is told of each, however long its boost lasts)
        again_ms: if(given_by_script, do: @default_cooldown_ms, else: again_ms(spell4_id)),
        script_opened: Map.get(record, :script_opened) == true,
        kind: Map.get(record, :kind),
        on_foot: Map.get(record, :on_foot) == true,
        moving: Map.get(record, :moving) == true,
        despawn: Map.get(record, :despawn) == true,
        path: Map.get(record, :path),
        prerequisite_id: Map.get(record, :prerequisite_id),
        center_height: height,
        height: height(creature_id),
        activates: Map.get(record, :activates) == true,
        call_id: Map.get(record, :call_id),
        targets_unit: Map.get(record, :targets_unit) == true,
        jump_to: nil,
        given_by_script: given_by_script
      }
    else
      _ -> nil
    end
  end

  # The trigger's centre: the spawn point, raised by the record's `center_height`, along the unit's own axis when it
  # leans (64 of the 125 Jumpshrooms 37703 by more than 10 degrees). A Platform unit's is raised straight up: a client on
  # one sends its place in the unit's own frame, which the server turns by the yaw alone (`Zone.Platforms`), so a player
  # who stands on the middle of a leaning cap is read as right above the spawn point.
  @platform 11
  defp pad_position(creature, height) do
    {x, y, z} = Map.get(creature, :spawn_position) || creature.entity.position
    {ux, uy, uz} = if get_in(creature, [:spawn_def, :entity_type]) == @platform, do: {0.0, 1.0, 0.0}, else: up(creature.entity)
    {x + ux * height, y + uy * height, z + uz * height}
  end

  # The unit's up axis in the world: turned by its roll and pitch, then by its yaw (as `Zone.Platforms` turns an offset).
  # The signs are inferred: of the four choices they bring the up axis of the leaning Jumpshrooms 37703 closest, on
  # average, to the normal of the terrain they stand on; the one looked at in the client leans that way.
  defp up(%{rotation: {yaw, pitch, roll}}) when is_number(yaw) and is_number(pitch) and is_number(roll) do
    {side, up, ahead} = {-:math.sin(roll), :math.cos(roll) * :math.cos(pitch), :math.cos(roll) * :math.sin(pitch)}
    {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
    {side * cos + ahead * sin, up, -side * sin + ahead * cos}
  end

  defp up(_entity), do: {0.0, 1.0, 0.0}

  # Distance from `point` to the segment `from`-`to` (0 when the segment has no length).
  defp segment_distance({x1, y1, z1}, {x2, y2, z2}, {px, py, pz}) do
    dx = x2 - x1
    dy = y2 - y1
    dz = z2 - z1
    length2 = dx * dx + dy * dy + dz * dz

    t =
      if length2 == 0 do
        0.0
      else
        (((px - x1) * dx + (py - y1) * dy + (pz - z1) * dz) / length2)
        |> max(0.0)
        |> min(1.0)
      end

    distance({x1 + t * dx, y1 + t * dy, z1 + t * dz}, {px, py, pz})
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
