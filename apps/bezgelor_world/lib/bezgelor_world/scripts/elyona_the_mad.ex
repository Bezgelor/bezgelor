defmodule BezgelorWorld.Scripts.ElyonaTheMad do
  @moduledoc """
  Elyona the Mad (Creature2 52295) in the Genesis Chamber of the Nursery, "Descent Into Madness" (9017).

  Five recordings of the live game, from July 2014 to 2019, show one fight, with the spells and the lines of Darkwitch
  Gurka (Ruins of Kel Voreth). One shows her cast bar for the whole fight (https://www.youtube.com/watch?v=GOnZat2tF1s),
  one the player's combat log (https://www.youtube.com/watch?v=g3JO2FrOqB0). What Gurka's encounter already says of a
  spell (the unit that carries a circle, the field on the ground) is read from it; the times are Elyona's own:

    * **Arcane Bolt** (63505) all through, from where she stands: it reaches 45 m, so the whole platform;
    * **Deadly Defilement** (44305, a 2 s bar): then five circles under each player, a second apart (the spell's own
      SpellPhase rows), each of which bursts 1.5 s later (44304);
    * below 66 %, **Afflicted Soil** (44303) with Deadly Defilement right after it;
    * below 30 %, **Blinding Dark** (44315), Afflicted Soil and Deadly Defilement, one right after the other.

  So each phase is a rotation that its first spell starts, and the rest follow as the cast before them ends (`@rotations`).
  Her interrupt armour is infinite.

  **Which rows hurt.** The bolt, the circles and Blinding Dark each have a damage row for normal and one for veteran
  content (Prerequisite 14409 or 37813, and 14893); Afflicted Soil has one row for both. The combat log's bolts, 4.9k to
  8.5k after armour, are above what the normal row gives before it (3,566), so her bolts are the veteran row's. The
  circles and Blinding Dark fit the normal rows and are too small for the veteran ones. She therefore counts as veteran,
  except while Blinding Dark is cast, and her circles never do.

  The client's tables also hold an older fight ("Q9017 World Boss": 58554, 58559, 58568, 58613, 58626, 58729, 58734, 70292,
  with Mad Disciples 53633, Mad Zealots 53634 and Spitfire Targets 53831). No recording shows any of it.

  Designed values: docs/design/designed-values.md, "Elyona the Mad".
  """
  use BezgelorWorld.Script.Encounter, creature: 52_295

  alias BezgelorWorld.Script.EncounterSpec

  @dark "Blinding Dark"
  @soil "Afflicted Soil"
  @defilement "Deadly Defilement"
  @circles "Deadly Defilement circles"

  # Her spells' place in the encounter's list, and how long each keeps her (Spell4 castTime).
  @order [@dark, @soil, @defilement, @circles]
  @cast_ms %{@dark => 4_000, @soil => 1_500, @defilement => 2_000}

  # Phase => its spells in order, the first one's delay on entering the phase, and how often the round starts.
  @rotations %{
    1 => %{spells: [@defilement], first_ms: 8_800, every_ms: 18_700},
    2 => %{spells: [@soil, @defilement], first_ms: 2_300, every_ms: 21_500},
    3 => %{spells: [@dark, @soil, @defilement], first_ms: 700, every_ms: 29_700}
  }

  # Blinding Dark's rows belong to the phase that starts as its bar ends (SpellPhase 6229), with a delay of 0.3 s: the flag
  # is held past both.
  @dark_lands_ms 4_600

  # The runner starts every spell's timer at the pull; `rotate/2` cancels them, long before this.
  @never_ms 3_600_000

  @normal 0
  @veteran 1

  @doc "A phase's rotation: its spells in order, the first one's delay and the round's period."
  def rotation(phase), do: Map.fetch!(@rotations, phase)

  @doc "Her encounter (`BezgelorWorld.Script.EncounterSpec`), for the registry."
  def encounter do
    gurka = gurka()

    EncounterSpec.parse_encounter(%{
      name: "Elyona the Mad",
      creature_id: 52_295,
      # (which of a spell's paired rows are hers: see above)
      difficulty: "veteran",
      leash_range: 100.0,
      auto_attack: [63_505],
      interrupt_armor: -1,
      helpers_inherit: true,
      phases: [
        %{id: 1, health_below: 100},
        %{id: 2, health_below: 66},
        %{id: 3, health_below: 30}
      ],
      abilities: [
        spell(@dark, gurka, %{target: "self"}),
        spell(@soil, gurka, %{field: true, target: "self", actions: [%{say: 441_389}]}),
        spell(@defilement, gurka, %{
          spell4_id: 44_305,
          hazard: nil,
          burst: nil,
          target: "self",
          actions: [%{say: 441_393}]
        }),
        @defilement
        |> spell(gurka, %{
          target: "all_players",
          target_range: 50.0,
          burst: %{count: 5, every_ms: 1_000},
          while_casting: true
        })
        |> Map.put(:name, @circles)
        |> put_in([:hazard, "level"], 50)
        # (on her side: a circle at her own feet spares her)
        |> put_in([:hazard, "faction"], "owner")
      ]
    })
  end

  # One of Gurka's abilities on normal, without her times and phases.
  defp spell(name, gurka, own) do
    gurka
    |> Map.fetch!(name)
    |> Map.take([:name, :spell4_id, :hazard])
    # (no spell has a time of its own: a phase starts its first, `rotate/2`)
    |> Map.merge(%{jitter_ms: 0, first_ms: @never_ms, every_ms: nil})
    |> Map.merge(own)
  end

  defp gurka do
    %{"encounters" => encounters} = BezgelorData.Instances.get("ruins-of-kel-voreth")
    %{"script" => %{"encounter" => block}} = Enum.find(encounters, &(&1["id"] == "gurka"))

    for %{"name" => name} = a <- block["abilities"], a["difficulty"] != "veteran", into: %{} do
      hazard = a["hazard"] && Map.new(a["hazard"], fn {k, v} -> {k, normal(v)} end)
      {name, %{name: name, spell4_id: normal(a["spell4_id"]), hazard: hazard}}
    end
  end

  defp normal(%{"normal" => value}), do: value
  defp normal(value), do: value

  # -- the rotation ----------------------------------------------------------------------

  @impl true
  def on_enter_combat(target, ctx), do: rotate(super(target, ctx), ctx)

  @impl true
  def on_damaged(attacker, amount, ctx), do: rotate(super(attacker, amount, ctx), ctx)

  @impl true
  def on_signal(name, data, ctx), do: rotate(super(name, data, ctx), ctx)

  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    result = super(name, data, ctx)

    # (no cast: she was busy, and tries again)
    case Encounter.chain(result, ctx, fn _ctx -> [] end) do
      {actions, state} ->
        if cast?(actions),
          do:
            {actions |> before(index) |> Kernel.++(next(Enum.at(@order, index), state.phase)),
             state},
          else: result
    end
  end

  def on_timer({:burst, _index, _n} = name, data, ctx) do
    {actions, state} = Encounter.chain(super(name, data, ctx), ctx, fn _ctx -> [] end)
    {normal_circles(actions), state}
  end

  def on_timer(:dark_landed, _data, _ctx), do: [{:set_flags, :self, %{difficulty: @veteran}}]
  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # She may die while the flag is on normal, and it would stay so in her next life.
  @impl true
  def on_death(killer, ctx),
    do:
      Encounter.chain(super(killer, ctx), ctx, fn _ctx ->
        [{:set_flags, :self, %{difficulty: @veteran}}]
      end)

  # A new phase: only its first spell is due (and the circles of a Deadly Defilement already cast). The phases before it
  # are over, also when one hit took her past them.
  defp rotate(result, ctx) do
    before = state(ctx).phase

    Encounter.chain(result, ctx, fn ctx ->
      case state(ctx).phase do
        phase when phase in [nil, before] ->
          []

        phase ->
          %{spells: [first | _], first_ms: ms} = rotation(phase)

          over =
            for {name, i} <- Enum.with_index(@order),
                before == nil or name != @circles,
                do: {:cancel_timer, {:ability, i}}

          {over ++ [due(first, ms)], Map.update!(state(ctx), :entered, &Enum.into(1..phase, &1))}
      end
    end)
  end

  # What follows a spell that has just been cast: the circles, the next of the round, and the next round.
  defp next(@circles, _phase), do: []

  defp next(name, phase) do
    %{spells: [first | _] = spells, every_ms: every} = rotation(phase)
    following = spells |> Enum.drop_while(&(&1 != name)) |> Enum.at(1)

    if(name == first, do: [due(first, every)], else: []) ++
      if(following, do: [due(following, @cast_ms[name])], else: []) ++
      if(name == @defilement, do: [due(@circles, @cast_ms[name])], else: [])
  end

  defp due(name, ms), do: {:timer, {:ability, Enum.find_index(@order, &(&1 == name))}, ms}

  defp cast?(actions), do: Enum.any?(actions, &(elem(&1, 0) == :cast))

  # -- which rows hurt -------------------------------------------------------------------

  defp before(actions, index) do
    case Enum.at(@order, index) do
      @dark ->
        [{:set_flags, :self, %{difficulty: @normal}}, {:timer, :dark_landed, @dark_lands_ms}] ++
          actions

      @circles ->
        normal_circles(actions)

      _ ->
        actions
    end
  end

  defp normal_circles(actions) do
    Enum.map(actions, fn
      {:set_flags, {:spawned, _} = circle, flags} ->
        {:set_flags, circle, Map.put(flags, :difficulty, @normal)}

      other ->
        other
    end)
  end
end
