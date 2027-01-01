defmodule BezgelorWorld.Scripts.SomeTestingRequired do
  @moduledoc """
  "Some Testing Required" (Quest2 5057, Exile; Snowfade Grounds, Whitevale; GitHub #2465): what retail's server script ran,
  after a recording of the quest from the live servers (Menelamdir, "WildStar Part 39", 2018,
  https://www.youtube.com/watch?v=docx-U2J2H0&t=3070, to 54:06).

  The objectives, by index: 0 listen to Alchemist Vikmos and Avra Darkos (7496, this script's), 1 to 4 feed the Tundra
  Jabbit, the Warm-Weather Jabbit, the Frost-Striped Pumera and the Warm-Weather Pumera (7226 to 7229, in any order, done
  by the general rule for a use).

    * **Before it**: the four "Flavor" animals stand round Vikmos in Vikmos' Snares, from the hand-in of "Obligatory
      Volunteers" (5056) until step 0 is done: the client's own gate for them (Prerequisite 6847; 6853 for their emitters).
      Each snare is a spell of the animal at the chain emitter beside it (28535, 28539, 28541, 28542), whose visual is the
      ring on its ankle and the beam. The client draws a beam only as the spell is cast, so a player who came later would
      miss it: these units are each player's own too.
    * **The player's own**: from the accepting on, Vikmos is his second Creature2 row (20803), which takes the quest in
      and gives the next; Avra (20540) comes in green smoke, walks up to him and they talk. Her last line to him does
      step 0: the player's own four animals ("Personal" in their descriptions) take the place of the others.
    * **A feeding**: Vikmos and Avra turn to the animal, the bait lies before it, and some seconds later the Datachron
      says what became of it. The two of Whitevale are well. The two warm-weather ones lose their snare, die, and lie
      there until the hand-in.
    * **The hand-in**: the animals are gone at once; Vikmos and Avra draw their conclusion and she leaves in her smoke.

  The scene belongs to who is near: it is taken away from a player who leaves the camp or the world, and set up again, by
  the quest's progress, as they come back. The talk then starts anew, unless step 0 was done.

  "The Snowfade Grounds" (5305) is taken in by the first Vikmos alone: while it is to be handed in he stays in view.

  Designed, with what the recording does not show: docs/design/designed-values.md, Quests, "Some Testing Required".
  """
  use BezgelorWorld.Script, map: 51, objectives: [7496]

  alias BezgelorProtocol.Packets.World.{
    ServerEntityDeathState,
    ServerStoryPanelCustomShow,
    ServerUnitInUse
  }

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.AvrasLair

  @quest 5057
  @volunteers 5056
  @accepted 1
  @achieved 2
  @completed 3
  @listen 7496
  @snowfade_grounds 5305

  @first_vikmos 19_921
  @vikmos 20_803
  @avra 20_540
  @bait 20_489

  # WorldLocation2 14790 and the way he looks there (over his workbench); 15306, where the smoke is.
  @vikmos_at {5240.362, -970.842, -113.272}
  @vikmos_yaw 2.722
  @bench {5238.3, -970.842, -108.7}
  @smoke_at {5238.524, -970.842, -119.386}
  @smoke_yaw 3.953
  # Before the table behind him: read off the recording, some 3 m from the smoke on the way she looks as she comes.
  @avra_at {5240.9, -970.842, -117.1}

  # Creature2 => its step's index, its "Flavor" twin, WorldLocation2 15189 to 15192 (Jabbithole's users saw each within 1 m
  # of it), its snare and the emitters that hold it (the twin's and its own), how far before it the bait lies, what the
  # Datachron says, and whether it dies.
  @animals %{
    20_480 => %{
      step: 1,
      twin: 20_038,
      at: {5236.732, -970.85, -114.258},
      yaw: -1.2605,
      snare: 28_542,
      emitters: {20_559, 20_804},
      bait: 0.9,
      text: 176_670,
      dies: false
    },
    20_478 => %{
      step: 2,
      twin: 20_034,
      at: {5238.534, -970.842, -117.657},
      yaw: -2.1856,
      snare: 28_541,
      emitters: {20_559, 20_804},
      bait: 0.9,
      text: 176_669,
      dies: true
    },
    20_481 => %{
      step: 3,
      twin: 20_039,
      at: {5244.667, -970.842, -110.564},
      yaw: 0.7387,
      snare: 28_535,
      emitters: {20_560, 20_805},
      bait: 2.0,
      text: 176_672,
      dies: false
    },
    20_479 => %{
      step: 4,
      twin: 20_037,
      at: {5245.52, -970.842, -115.17},
      yaw: 1.3818,
      snare: 28_539,
      emitters: {20_560, 20_805},
      bait: 2.0,
      text: 176_671,
      dies: true
    }
  }
  @fed Map.keys(@animals)
  @flavor for {_, %{twin: twin}} <- @animals, do: twin

  # The chain emitters beside the two jabbits and beside the two pumeras: WorldLocation2 15589 and 15590.
  @jabbits_emitter {{5235.329, -970.91, -116.618}, 1.0433}
  @pumeras_emitter {{5247.881, -970.842, -111.89}, -1.85}
  @emitters %{
    flavor: %{20_559 => @jabbits_emitter, 20_560 => @pumeras_emitter},
    own: %{20_804 => @jabbits_emitter, 20_805 => @pumeras_emitter}
  }
  @flavor_units @flavor ++ Map.keys(@emitters.flavor)
  @own_units @fed ++ Map.keys(@emitters.own)

  @levels %{@vikmos => 30, @avra => 50, 20_479 => 24, 20_481 => 24, 20_037 => 24, 20_039 => 24}

  # VisualEffect 18234: the green smoke of the pads out of Avra's Lair (Spell4 43997 to 43999).
  @smoke 18_234
  # `$(self.visual=131)` of a line: the speaker talks with their hands (Default_Talk).
  @talks 131
  # Emotes 27, "bow", 325, "toss", and 20, "kneel", which holds until the StandState changes.
  @bow 27
  @kneel 20
  @toss 325

  # ms after the accepting (after the player's client is through its loading screen, when they come back).
  @talk [
    {0, :smoke_in},
    {2_000, :avra_comes},
    {3_500, :avra_turns},
    {3_650, {:line, @avra, 177_534}},
    {6_300, :vikmos_turns},
    {6_900, {:line, @vikmos, 177_535}},
    {7_200, :bow},
    {10_650, {:line, @avra, 177_695}},
    {10_650, :heard},
    {10_900, :kneel},
    {14_100, :rise},
    {14_900, {:line, @vikmos, 177_696}}
  ]

  # ms after the hand-in.
  @conclusion [
    {4_650, :vikmos_turns},
    {5_100, {:line, @vikmos, 177_697}},
    {11_100, {:line, @avra, 177_698}},
    {16_000, :throw},
    {16_500, :smoke_out},
    {17_500, :avra_gone},
    {17_650, {:line, @vikmos, 177_699}},
    {20_000, :vikmos_back}
  ]
  @scenes [talk: @talk, conclusion: @conclusion]

  # ms after a feeding.
  @bait_ms 300
  @dead_ms 3_200
  @well_ms 3_800

  # An animal that died before is dead again so long after it is set up anew.
  @again_ms 100
  @loading_check_ms 250

  @doc "How near Vikmos a player has the scene, in metres."
  def near, do: 130.0

  @doc false
  def animals, do: @animals

  # -- who has the scene ----------------------------------------------------------------------------

  @impl true
  def on_signal(:near, player, ctx) when is_integer(player), do: set_up(ctx, player)

  # (Who dies in the camp is out of his range as well, and is still there.)
  def on_signal(:left, player, ctx) do
    case Context.player(ctx, player) do
      %{alive?: false} -> if near?(ctx, player), do: :ok, else: take_away(ctx, player)
      _ -> take_away(ctx, player)
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, @accepted, _old, ctx),
    do: if(near?(ctx, player), do: set_up(ctx, player), else: :ok)

  def on_quest_state_change(%{guid: player}, @volunteers, @completed, _old, ctx),
    do: if(near?(ctx, player), do: set_up(ctx, player), else: :ok)

  def on_quest_state_change(%{guid: player}, @quest, @achieved, _old, ctx),
    do: busy(ctx, player, false)

  # (A tester's command can complete it out of its order: whatever stands of the talk goes then too.)
  def on_quest_state_change(%{guid: player}, @quest, @completed, _old, ctx) do
    over = timers(player) ++ gone(@flavor_units ++ @own_units, player)

    cond do
      here?(ctx, @avra, player) ->
        over ++ beat(:rise, player, ctx) ++ busy(ctx, player, true) ++ play(:conclusion, player)

      near?(ctx, player) ->
        over ++ busy(ctx, player, false) ++ actions(set_up(ctx, player))

      true ->
        :ok
    end
  end

  # Dropped: the first Vikmos is back by his own gate, and the animals are what they were before.
  def on_quest_state_change(%{guid: player}, @quest, _new, _old, ctx) do
    if near?(ctx, player),
      do: pair_gone(player) ++ flavor(ctx, player),
      else: take_away(ctx, player)
  end

  # Taken, or handed in or dropped, before the eyes of the two.
  def on_quest_state_change(%{guid: player}, @snowfade_grounds, new, _old, ctx) do
    cond do
      Context.spawned(ctx, {@vikmos, player}) == [] ->
        if near?(ctx, player), do: set_up(ctx, player), else: :ok

      new == @achieved ->
        [{:show_to, player, {:creature_id, @first_vikmos}}]

      true ->
        [{:hide_from, player, {:creature_id, @first_vikmos}}]
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: take_away(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  defp set_up(ctx, player) do
    quest = Context.quest_state(ctx, player, @quest)

    cond do
      here?(ctx, @vikmos, player) ->
        :ok

      # (While 5305 is to be handed in the first Vikmos stands there alone, and gives the next quests too.)
      quest == @completed ->
        gone(@flavor_units, player) ++
          if(needs_first?(ctx, player), do: [], else: vikmos(ctx, player))

      quest in [@accepted, @achieved] and listened?(ctx, player) ->
        gone(@flavor_units, player) ++
          vikmos(ctx, player) ++
          avra(player, @avra_at) ++
          [{:face, who(@avra, player), @vikmos_at}, {:timer, {:busy, player}, 0}] ++
          animals(ctx, player)

      quest == @accepted ->
        vikmos(ctx, player) ++
          flavor(ctx, player) ++ [{:timer, {:busy, player}, 0}, {:timer, {:talk, player}, 0}]

      Context.quest_state(ctx, player, @volunteers) == @completed ->
        flavor(ctx, player)

      true ->
        :ok
    end
  end

  defp here?(ctx, unit, player), do: Context.spawned(ctx, {unit, player}) != []

  # A player who comes back with the quest achieved is sent the first Vikmos too, who also takes it in
  # (`Zone.VisibilityGates`, the stand-ins): he goes as the second one comes, unless he is needed for 5305.
  defp vikmos(ctx, player) do
    hide =
      if needs_first?(ctx, player),
        do: [],
        else: [{:hide_from, player, {:creature_id, @first_vikmos}}]

    hide ++ stand(player, @vikmos, @vikmos_at, @vikmos_yaw)
  end

  defp needs_first?(ctx, player),
    do: Context.quest_state(ctx, player, @snowfade_grounds) == @achieved

  defp actions(:ok), do: []
  defp actions(actions), do: actions

  defp avra(player, at), do: stand(player, @avra, at, @smoke_yaw)

  defp flavor(ctx, player) do
    if here?(ctx, hd(@flavor), player),
      do: [],
      else:
        snared(player, :flavor, fn _animal, %{twin: twin, emitters: {emitter, _}} ->
          {twin, emitter}
        end)
  end

  defp animals(ctx, player) do
    progress = Context.quest_objectives(ctx, player, @quest) || []

    dead =
      for {animal, %{step: step, dies: true}} <- @animals,
          (Enum.at(progress, step) || 0) >= 1,
          do: {:timer, {:dead, animal, player}, @again_ms}

    snared(player, :own, fn animal, %{emitters: {_, emitter}} -> {animal, emitter} end) ++ dead
  end

  # The emitters, and the animals of `pick` in their snares. (A cast turns its caster to the target: each keeps looking the
  # way it stands.)
  defp snared(player, set, pick) do
    emitters = for {emitter, {at, yaw}} <- @emitters[set], do: stand(player, emitter, at, yaw)

    animals =
      for {animal, %{at: at, yaw: yaw, snare: snare} = place} <- @animals do
        {unit, emitter} = pick.(animal, place)

        stand(player, unit, at, yaw) ++
          [
            {:cast, who(unit, player), snare, who(emitter, player),
             [hold_facing: ahead(at, yaw, 5.0)]}
          ]
      end

    List.flatten(emitters ++ animals)
  end

  defp stand(player, creature, at, yaw) do
    [
      {:spawn, creature, at,
       only_for: player, tag: {creature, player}, yaw: yaw, level: Map.get(@levels, creature, 1)},
      {:set_flags, who(creature, player), %{passive: true, invulnerable: true}}
    ]
  end

  defp take_away(ctx, player) do
    if here?(ctx, @vikmos, player) or here?(ctx, hd(@flavor), player),
      do: pair_gone(player) ++ gone(@flavor_units, player),
      else: :ok
  end

  # The scene but for the "Flavor" animals.
  defp pair_gone(player) do
    timers(player) ++
      gone([@avra, @vikmos | @own_units], player) ++
      [{:show_to, player, {:creature_id, @first_vikmos}}]
  end

  defp gone(units, player) do
    feedings =
      for animal <- @fed,
          animal in units,
          action <- [
            {:cancel_timer, {:bait, animal, player}},
            {:cancel_timer, {:eaten, animal, player}},
            {:cancel_timer, {:dead, animal, player}},
            {:despawn, {:spawned, {@bait, animal, player}}}
          ],
          do: action

    feedings ++ for unit <- units, do: {:despawn, who(unit, player)}
  end

  defp timers(player) do
    [{:cancel_timer, {:talk, player}}, {:cancel_timer, {:busy, player}}] ++
      for {scene, beats} <- @scenes,
          {_beat, n} <- Enum.with_index(beats),
          do: {:cancel_timer, {scene, n, player}}
  end

  # -- the talk and the conclusion ------------------------------------------------------------------

  # From the accepting until the animals are fed, and from the hand-in until Avra is gone, the recording shows no mark of a
  # next quest over Vikmos: he is in use, and the client draws none.
  @impl true
  def on_timer({:busy, player}, _data, ctx),
    do: busy(ctx, player, Context.quest_state(ctx, player, @quest) == @accepted)

  # The player is there for the server while their client still loads: the talk waits for that.
  def on_timer({:talk, player}, _data, ctx) do
    case Context.player(ctx, player) do
      %{arriving?: true} -> [{:timer, {:talk, player}, @loading_check_ms}]
      nil -> :ok
      _ -> play(:talk, player)
    end
  end

  def on_timer({scene, _n, player}, beat, ctx) when scene in [:talk, :conclusion],
    do: beat(beat, player, ctx)

  # -- a feeding ------------------------------------------------------------------------------------

  def on_timer({:bait, animal, player}, _data, _ctx) do
    %{at: at, yaw: yaw, bait: metres} = @animals[animal]
    before = ahead(at, yaw, metres)

    [{:spawn, @bait, before, only_for: player, tag: {@bait, animal, player}, level: 1}]
  end

  def on_timer({:eaten, animal, player}, _data, ctx) do
    %{text: text, dies: dies} = @animals[animal]

    [
      {:despawn, {:spawned, {@bait, animal, player}}},
      {:packet, player, ServerStoryPanelCustomShow.new(:default, text, duration_ms: 5_000)}
    ] ++ if(dies, do: dead(ctx, animal, player), else: [])
  end

  def on_timer({:dead, animal, player}, _data, ctx), do: dead(ctx, animal, player)
  def on_timer(_name, _data, _ctx), do: :ok

  # From the step, not from the use: a fed animal that is used again does nothing.
  @impl true
  def on_objective_update(%{guid: player}, @quest, step, progress, ctx)
      when step in 1..4 and progress >= 1 do
    {animal, %{at: at, dies: dies}} = Enum.find(@animals, fn {_animal, a} -> a.step == step end)

    if Context.spawned(ctx, {animal, player}) == [] do
      :ok
    else
      [
        {:face, who(@vikmos, player), level_with(at, @vikmos_at)},
        {:face, who(@avra, player), level_with(at, @avra_at)},
        {:timer, {:bait, animal, player}, @bait_ms},
        {:timer, {:eaten, animal, player}, if(dies, do: @dead_ms, else: @well_ms)}
      ]
    end
  end

  def on_objective_update(_player, _quest, _step, _progress, _ctx), do: :ok

  # Dead for the player's client alone: a creature the zone takes for dead is cleared away after 30 s, and these lie there
  # until the hand-in.
  defp dead(ctx, animal, player) do
    for guid <- Context.spawned(ctx, {animal, player}),
        action <- [
          {:remove_aura, guid, @animals[animal].snare, :any},
          {:packet, player, %ServerEntityDeathState{unit_id: guid, dead: true}}
        ],
        do: action
  end

  # -- the beats ------------------------------------------------------------------------------------

  defp play(scene, player) do
    for {{ms, beat}, n} <- Enum.with_index(@scenes[scene]),
        do: {:timer, {scene, n, player}, ms, beat}
  end

  defp beat(:smoke_in, player, _ctx),
    do: avra(player, @smoke_at) ++ [{:visual_effect, who(@avra, player), @smoke}]

  defp beat(:avra_comes, player, _ctx), do: [{:move_to, who(@avra, player), @avra_at, 2.2}]
  defp beat(:avra_turns, player, _ctx), do: [{:face, who(@avra, player), @vikmos_at}]
  defp beat(:vikmos_turns, player, _ctx), do: [{:face, who(@vikmos, player), @avra_at}]

  defp beat(:vikmos_back, player, ctx),
    do: [{:face, who(@vikmos, player), @bench} | busy(ctx, player, false)]

  defp beat(:bow, player, _ctx), do: [{:emote, who(@vikmos, player), @bow, :silent}]

  defp beat(:kneel, player, _ctx), do: [{:emote, who(@vikmos, player), @kneel, :silent}]
  defp beat(:rise, player, _ctx), do: [{:stand_state, who(@vikmos, player), 0, 0}]

  defp beat(:heard, player, ctx),
    do:
      [{:advance_objective, player, @listen, 1}] ++
        gone(@flavor_units, player) ++ animals(ctx, player)

  defp beat(:throw, player, _ctx), do: [{:emote, who(@avra, player), @toss, :silent}]
  defp beat(:smoke_out, player, _ctx), do: [{:visual_effect, who(@avra, player), @smoke}]
  defp beat(:avra_gone, player, _ctx), do: [{:despawn, who(@avra, player)}]

  defp beat({:line, speaker, text_id}, player, _ctx) do
    talks = if gesture?(text_id), do: [{:visual_effect, who(speaker, player), @talks}], else: []
    [{:say, who(speaker, player), AvrasLair.line(text_id)} | talks]
  end

  defp gesture?(text_id) do
    {:ok, text} = BezgelorData.get_text(text_id)
    text =~ "$(self.visual=#{@talks})"
  end

  # -- helpers --------------------------------------------------------------------------------------

  defp busy(ctx, player, busy?) do
    for guid <- Context.spawned(ctx, {@vikmos, player}),
        do: {:packet, player, %ServerUnitInUse{unit_id: guid, in_use: busy?}}
  end

  defp who(creature, player), do: {:spawned, {creature, player}}

  # The point `metres` before a unit that looks along `yaw`.
  defp ahead({x, y, z}, yaw, metres),
    do: {x - :math.sin(yaw) * metres, y, z - :math.cos(yaw) * metres}

  # (at the looker's own height: `CreatureCombat.script_face/4` tilts a unit to a point higher or lower)
  defp level_with({x, _, z}, {_, y, _}), do: {x, y, z}

  defp listened?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @achieved or
      match?([done | _] when done >= 1, Context.quest_objectives(ctx, player, @quest))
  end

  defp near?(ctx, player) do
    case Context.player(ctx, player) do
      %{position: at} -> Context.distance(at, @vikmos_at) <= near()
      _ -> false
    end
  end
end

defmodule BezgelorWorld.Scripts.SomeTestingRequired.Camp do
  @moduledoc """
  Who comes to the camp and leaves it, told by the first Alchemist Vikmos (19921), who stands there for the zone also when
  a player does not see him (`BezgelorWorld.Scripts.SomeTestingRequired`).
  """
  use BezgelorWorld.Script, creature: 19_921, range: 130.0

  @impl true
  def on_enter_range(%{guid: player}, _ctx), do: [{:signal, :map, :near, player}]

  @impl true
  def on_exit_range(%{guid: player}, _ctx), do: [{:signal, :map, :left, player}]
end
