defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Icebox do
  @moduledoc """
  Icebox Mk. 2 (objective 4498; Creature2 67757 / 71205): the encounter block in `protogames-academy.json`
  (his melee swings, Blast, interrupt armor that cannot be broken) plus the Frost Machine.
  Research: `docs/dungeons/protogames-academy.md`, `docs/research/2026-10-12-protogames-academy.md`.

    * He melees his target and Blasts it (a 25 m line) on a short cooldown of our choosing. Nothing of his can be
      interrupted: his interrupt armor is -1, armor that cannot be broken.
    * **The Frost Machine** (`extra.frost_machine`, Creature2 67738) stands in the middle of the arena from the start:
      the map script spawns it with him (the same phase of `spawns`), he a few metres in front of it towards the party.
      It does nothing until `first_ms` (18 s, veteran 10 s) after he is pulled.
    * Then it casts **Frost Blast**: it turns to face one of the four `safe_yaw_degrees` and casts `spell`
      (79253, the client's 10 s cast) on itself. The spell's telegraph (TelegraphDamage 14208) is a Pie, which covers
      the whole 90 m around the machine **except** the 90 degree wedge in front of it (NexusForever's reading of the
      shape, and our telegraph test's): the quadrant it faces is the safe one and the other three are hit.
    * As the cast ends it proxies the Frost Blast Aura (76576, `aura_ms` 10 s): its cast bar and its telegraphs show
      for the whole 10 s, whether it takes anyone or not (`keep_aura_open`). The frost is a field: every `tick_ms` (1 s, the aura's tickTime) from the moment the cast
      ends, whoever stands in the aura's telegraphs then (`aura_telegraphs`: the Pie 14164 and the 8 m circle 14207)
      takes `damage_spell` (77408, the client's "Frost Machine - Damage"), cast by the machine at them. Who stepped
      out is no longer hit, who stepped in is, and the field runs whether anyone stood in it as the cast ended or not.
    * As each cast begins every player sees **"Beware! The Frost Machine has activated!"** (`alert_text`, 635000) in
      the client's own warning panel (ServerStoryPanelCustomShow, the urgent type).
    * **Melee Mechs** (`mechs`): three come out of the machine as each cast begins, from the second cast on
      (`mechs.from_cast`). A wave is skipped while a mech of an earlier wave is still alive; after `mechs.chances` (3)
      skipped waves in the fight they come every wave, alive or not, until he dies or the group wipes.
    * On veteran four come, from the first cast on, and the machine casts every 30 s (`gap_ms` 15 s).
    * The next cast starts `gap_ms` (0) after the aura ends (a 20 s cycle: the 10 s cast, the 10 s aura), facing
      another of the four directions, chosen at random but never the one before. It goes on until he dies.
    * Phineas (`lines.speaker`, Creature2 68342) says `lines.first_cast` at the first cast and, from the first cast that
      can bring mechs, one of `lines.mechs` every `lines.mechs_every` (7) casts, in turn.

  The field is the script's, not the spell pipeline's: the aura's periodic Damage row (76576, tickTime 1 s, a 10 s
  duration) becomes a damage over time on whoever stood in the telegraph as the aura began (`Spell.Caster`), so the
  Frost Blast cast spares every player and the script does the ticks. A general rule for such fields (a periodic row
  of an Aura spell that takes its targets again at each tick) would replace this.

  The machine cannot be attacked or killed, never moves and attacks nobody (its `frost-machine` kit). A wipe takes him,
  the machine and the mechs away (the map script's phase); his death takes the machine and the mechs.

  Signals to the map script: `boss_engaged` / `boss_reset` / `boss_down` (the JSON's). A Frost Machine Damage that takes
  a player loses Just Right (4518): the map script's `on_creature_spell/4`.
  """
  use BezgelorWorld.Script.Encounter

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @mechs "mechs"
  # (how far from the machine the point it is turned to look at lies: any distance does)
  @look_m 10.0

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.merge(state(ctx), fresh())} end)

  # (`machine`: whether the Frost Machine has been started in this fight; `safe`: the direction, in degrees, the last cast
  # left safe; `blasts`: how many it has cast; `skipped`: the mech waves skipped because mechs were still alive)
  defp fresh, do: %{machine: false, safe: nil, blasts: 0, skipped: 0}

  @impl true
  def on_enter_combat(target, ctx), do: Encounter.chain(super(target, ctx), ctx, &start/1)

  @impl true
  def on_timer(:frost_blast, _data, ctx), do: frost_blast(ctx)
  def on_timer(:frost_tick, ticks_left, ctx), do: frost_tick(ctx, ticks_left)
  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      {actions, state} = reset(ctx)
      machine_gone = if is_integer(config(ctx)["creature"]), do: [{:despawn, {:creature_id, config(ctx)["creature"]}}], else: []
      {actions ++ machine_gone, state}
    end)
  end

  defp reset(ctx),
    do: {[{:cancel_timer, :frost_blast}, {:cancel_timer, :frost_tick}, {:despawn, {:spawned, @mechs}}], Map.merge(state(ctx), fresh())}

  # He is pulled: the machine's first cast `first_ms` later. Once a fight.
  defp start(ctx) do
    s = state(ctx)

    if s.machine == false do
      mechanic(ctx, "frost_machine", "active")
      {[{:timer, :frost_blast, config(ctx)["first_ms"] || 0}], %{s | machine: true}}
    else
      :ok
    end
  end

  # A Frost Blast: the machine faces the quadrant it leaves safe (any of the four but the last one's) and casts, sparing
  # every player (its aura's frost is the script's, `frost_tick/2`) and keeping the aura drawn for its 10 s; the alert,
  # Phineas's line and the mechs of the cast; the frost as the cast ends; the next cast `gap_ms` after the aura ends.
  defp frost_blast(ctx) do
    s = state(ctx)
    cfg = config(ctx)

    case machine(ctx) do
      %{guid: guid, position: {x, y, z}} ->
        choices = (cfg["safe_yaw_degrees"] || [0, 90, 180, 270]) -- [s.safe]
        safe = Enum.random(choices)
        yaw = safe * :math.pi() / 180
        mechanic(ctx, "frost_blast", "safe_#{safe}")
        players = Enum.map(Context.players(ctx), & &1.guid)
        ticks = max(div(cfg["aura_ms"], cfg["tick_ms"]), 1)
        n = s.blasts + 1
        {wave, skipped} = wave(ctx, n, s.skipped)

        {[
           {:face, guid, look_at({x, y, z}, safe)},
           {:cast, guid, cfg["spell"], guid, hold_facing: true, spared: players, keep_aura_open: true}
         ] ++
           alert(cfg) ++
           line(ctx, n) ++
           if(wave, do: mechs(ctx, {x, y, z}, yaw), else: []) ++
           [{:timer, :frost_tick, cfg["cast_ms"], ticks}, {:timer, :frost_blast, cfg["cast_ms"] + cfg["aura_ms"] + cfg["gap_ms"]}],
         %{s | safe: safe, blasts: n, skipped: skipped}}

      _ ->
        :ok
    end
  end

  # One second of the frost: whoever stands in the aura's telegraphs now, placed on the machine facing the safe quadrant.
  defp frost_tick(ctx, ticks_left) do
    s = state(ctx)
    cfg = config(ctx)

    case machine(ctx) do
      %{guid: guid, position: position} when is_integer(s.safe) ->
        shapes = BossKit.shapes(cfg["aura_telegraphs"] || [])
        hit = BossKit.players_inside(ctx, shapes, position, s.safe * :math.pi() / 180)
        # (a cast at a player turns the caster to them first; it must keep facing the safe quadrant instead: the client
        # draws the aura's telegraphs along the machine's heading, so a turn swings the safe wedge onto that player)
        at = look_at(position, s.safe)
        casts = for p <- hit, do: {:cast, guid, cfg["damage_spell"], p.guid, hold_facing: at}
        next = if is_integer(ticks_left) and ticks_left > 1, do: [{:timer, :frost_tick, cfg["tick_ms"], ticks_left - 1}], else: []
        casts ++ next

      _ ->
        :ok
    end
  end

  # Whether cast `n` brings mechs, and the skipped waves after it: none before `from_cast`; a wave while a mech of an
  # earlier one is alive is skipped, until `chances` waves have been skipped in the fight, and from then on every wave comes.
  defp wave(ctx, n, skipped) do
    m = config(ctx)["mechs"] || %{}

    cond do
      n < (m["from_cast"] || 1) -> {false, skipped}
      skipped >= (m["chances"] || 0) -> {true, skipped}
      mechs_alive?(ctx) -> {false, skipped + 1}
      true -> {true, skipped}
    end
  end

  defp mechs_alive?(ctx), do: Enum.any?(Context.spawned(ctx, @mechs), &match?(%{alive?: true}, Context.creature(ctx, &1)))

  # "Beware! The Frost Machine has activated!": the client's own warning panel (the StoryPanel add-on's urgent type),
  # by its LocalizedText id.
  defp alert(cfg) do
    case cfg["alert_text"] do
      id when is_integer(id) -> [{:packet, :players, BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow.new(:urgent, id)}]
      _ -> []
    end
  end

  # Phineas's line for cast `n`: `first_cast` at the first; from the first mech cast, one of `mechs` every `mechs_every`
  # casts, taking turns.
  defp line(ctx, n) do
    l = config(ctx)["lines"] || %{}
    from = get_in(config(ctx), ["mechs", "from_cast"]) || 1
    every = l["mechs_every"] || 7
    mech_lines = l["mechs"] || []
    k = n - from

    id =
      cond do
        n == 1 and is_integer(l["first_cast"]) -> l["first_cast"]
        k >= 0 and rem(k, every) == 0 and mech_lines != [] -> Enum.at(mech_lines, rem(div(k, every), length(mech_lines)))
        true -> nil
      end

    say(l["speaker"], id)
  end

  # A line of Phineas's (the client's text by its id, for the voice-over, and the words as an NPC say), as his scenes say them.
  defp say(speaker, id) when is_integer(speaker) and is_integer(id) do
    case BezgelorData.get_text(id) do
      {:ok, text} ->
        words = text |> String.replace(~r/\$\(self\.visual=\d+\)/, "") |> String.trim()
        [{:say, {:creature_id, speaker}, {:line, id}}, {:say, {:creature_id, speaker}, words}]

      _ ->
        []
    end
  end

  defp say(_speaker, _id), do: []

  # The point the machine looks at to face the safe quadrant (`degrees`): a unit faces -Z at yaw 0, so the point lies
  # at (-sin, -cos) of the yaw.
  defp look_at({x, y, z}, degrees) do
    yaw = degrees * :math.pi() / 180
    {x - :math.sin(yaw) * @look_m, y, z - :math.cos(yaw) * @look_m}
  end

  # The Melee Mechs of a cast, spread on a circle about the machine.
  defp mechs(ctx, {x, y, z}, yaw) do
    case config(ctx)["mechs"] do
      %{"creature" => id, "count" => n} = m when is_integer(id) and is_integer(n) and n > 0 ->
        r = (m["radius"] || 4.0) / 1

        spawns =
          for i <- 0..(n - 1) do
            a = yaw + 2 * :math.pi() * i / n
            {:spawn, id, {x - :math.sin(a) * r, y, z - :math.cos(a) * r}, [tag: @mechs, count: 1, faction: m["faction"] || 233, aggro: true, yaw: a] ++ level(ctx)}
          end

        spawns ++ mechs_chat(m)

      _ ->
        []
    end
  end

  # "Melee Mechs have joined the fight!" in every player's chat log, the Datachron channel (`mechs.chat`, 635004:
  # "$m(creature=68242) have joined the fight!"; `$m(...)` is the creature's name, plural).
  @datachron 23
  defp mechs_chat(%{"chat" => id}) when is_integer(id) do
    case BezgelorData.get_text(id) do
      {:ok, text} ->
        text = Regex.replace(~r/\$m\(creature=(\d+)\)/, text, fn _, c -> plural_name(String.to_integer(c)) end)
        [{:packet, :players, %BezgelorProtocol.Packets.World.Chat.ServerChat{channel_type: @datachron, text: text}}]

      _ ->
        []
    end
  end

  defp mechs_chat(_), do: []

  # A creature's name, plural: the text's own `{p:...}` plural when it has one ("Mordesh{p:Mordesh}"), else with an "s".
  defp plural_name(creature_id) do
    with {:ok, %{name_text_id: t}} <- BezgelorData.get_creature(creature_id), {:ok, name} <- BezgelorData.get_text(t) do
      case Regex.run(~r/^(.*)\{p:(.*)\}$/, name) do
        [_, _, plural] -> plural
        _ -> name <> "s"
      end
    else
      _ -> "Enemies"
    end
  end

  # The machine, if it stands (the map script spawned it with him).
  defp machine(ctx) do
    case config(ctx)["creature"] do
      id when is_integer(id) -> ctx |> Context.creatures(id) |> Enum.find(&Map.get(&1, :alive?, true))
      _ -> nil
    end
  end

  defp config(ctx), do: args(ctx).extra["frost_machine"] || %{}

  defp level(ctx) do
    case (Context.owner(ctx) || %{})[:level] do
      level when is_integer(level) -> [level: level]
      _ -> []
    end
  end

  defp mechanic(ctx, mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: Context.args(ctx).name, mechanic: mechanic, outcome: outcome})
end
