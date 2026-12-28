defmodule BezgelorWorld.Scripts.Housing.Eggbeater do
  @moduledoc """
  Eggbeater (challenge 681), the challenge of the Webbed Wood (plug 271): "Destroy as many Spider
  Eggs as you can", 15 in 5:00. The plug's Invisible Spawn Point (Creature2 49421) stands at the far
  end of its path (`BezgelorWorld.Housing.PlugChallenges`); this module is its script, which keeps
  Anachronondax (39823) there.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: four recordings, and the
  client tables):

    * Anachronondax, a giant spider, waits at the far end of the path; she fights with Pinch, Slice
      and Venomous Mandible (a long rectangle in front of her) and follows the player along the
      whole path;
    * while she fights she lays eggs where she stands, with no cast, about one every 5 to 10 s: a
      Spider Egg (39835, hostile, one hit breaks it) or a Tainted Spider Egg (46800, neutral, about
      player height), in no visible order;
    * a Spider Egg broken counts one, and the first one broken starts the challenge (the tracker
      appears at 1/15); a Tainted one never counts: broken, by a player or by her Venomous Mandible,
      it gives Anachronondax's Brood (46812), which attacks, or Squished Spider Entrails (46804), a
      green pool whose touch snares ("Slowed by sticky spider entrails!", Spell4 45479);
    * the fifteenth completes it; she stays and keeps fighting and laying.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): she is spawned for a player
  on the plot at that player's level (within her row's 6 to 99, as the Lost Souls of the Spooky
  Graveyard are), and again `respawn_ms/0` after she dies; her death fails the run of every player
  who runs Eggbeater on the plot (`Anachronondax`). The egg's pace and kinds, the Tainted egg's
  lifetime and what it gives: `BezgelorWorld.Scripts.Housing.Anachronondax`,
  `BezgelorWorld.Scripts.Housing.SpiderEgg`.

  Logs `[Eggbeater]`.
  """
  use BezgelorWorld.Script, creature: [49_421], name: "SpiderlandSpawnPoint"

  require Logger

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 681
  @plug 271
  @spawn_point 49_421
  @anachronondax 39_823
  @spider_egg 39_835
  @tainted_egg 46_800
  @brood 46_812
  @entrails 46_804
  @snare 45_479

  @doc "Challenge 681."
  def challenge, do: @challenge

  @doc "The Webbed Wood's spawn point (Creature2 49421)."
  def spawn_point, do: @spawn_point

  @doc "Anachronondax (Creature2 39823)."
  def anachronondax, do: @anachronondax

  @doc "The Spider Egg (39835), the one that counts."
  def spider_egg, do: @spider_egg

  @doc "The Tainted Spider Egg (46800)."
  def tainted_egg, do: @tainted_egg

  @doc "Anachronondax's Brood (46812), from a Tainted egg."
  def brood, do: @brood

  @doc "Squished Spider Entrails (46804), from a Tainted egg."
  def entrails, do: @entrails

  @doc "Spell4 45479, the entrails' snare (CCStateSet Snare, 8 s)."
  def snare, do: @snare

  @doc "Anachronondax's level range (her Creature2 row): a player's level is held within it."
  def levels, do: 6..99

  @doc "How long after she died she is back (ms; a guess)."
  def respawn_ms, do: 30_000

  @doc "How often the spawn point looks at the plot (ms)."
  def watch_ms, do: 1_000

  @doc "A level held within a range."
  @spec level_in(integer() | nil, Range.t()) :: integer()
  def level_in(level, first..last//_) when is_integer(level), do: level |> max(first) |> min(last)
  def level_in(_level, first.._//_), do: first

  @impl true
  def on_load(ctx) do
    if plug?(ctx) do
      {[
         {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
         {:auto_attack, :self, false},
         {:timer, :watch, 0}
       ], %{respawn_at: nil}}
    else
      {[], %{respawn_at: nil}}
    end
  end

  @impl true
  def on_unload(_ctx), do: [{:despawn, {:spawned, :anachronondax}}]

  # A player on the plot and no Anachronondax: she comes, at that player's level.
  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    now = Context.now(ctx)
    area = area(ctx)

    alive? =
      Enum.any?(Context.spawned(ctx, :anachronondax), fn guid ->
        match?(%{alive?: true}, Context.creature(ctx, guid))
      end)

    visitor =
      Enum.find(Context.players(ctx), &(&1.alive? and PlugChallenges.inside?(area, &1.position)))

    # (`respawn_at` nil: she may come now; the script clock is monotonic and may be below zero)
    if not alive? and visitor != nil and (s.respawn_at == nil or now >= s.respawn_at) do
      level = level_in(visitor.level, levels())

      Logger.debug(
        "[Eggbeater] Anachronondax comes at level #{level} on plot #{inspect(plot(ctx))}"
      )

      {[
         {:despawn, {:spawned, :anachronondax}},
         {:spawn, @anachronondax, :self,
          keep_height: true,
          level: level,
          yaw: yaw(ctx),
          tag: :anachronondax,
          script_data: Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug, :area])},
         {:timer, :watch, watch_ms()}
       ], s}
    else
      [{:timer, :watch, watch_ms()}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # She died (`Anachronondax`): the runs on the plot fail, and she is back after a while.
  @impl true
  def on_signal(:fallen, %{plot: plot}, ctx) do
    if plot == plot(ctx) do
      area = area(ctx)

      fails =
        for p <- Context.players(ctx),
            Context.challenge(ctx, p.guid, @challenge) != nil,
            PlugChallenges.inside?(area, p.position),
            do: {:challenge, p.guid, :fail, @challenge}

      Logger.debug(
        "[Eggbeater] Anachronondax fell on plot #{inspect(plot)}: #{length(fails)} runs fail"
      )

      {fails, %{Context.state(ctx) | respawn_at: Context.now(ctx) + respawn_ms()}}
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp plug?(ctx), do: (Context.spawn_data(ctx) || %{})[:plug] == @plug

  defp yaw(ctx) do
    case Context.owner(ctx) do
      %{rotation: {yaw, _, _}} when is_number(yaw) -> yaw / 1
      _ -> 0.0
    end
  end

  @doc false
  def area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]

  @doc false
  def plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.Anachronondax do
  @moduledoc """
  Anachronondax (Creature2 39823), the Webbed Wood's spider (`BezgelorWorld.Scripts.Housing.Eggbeater`).
  She swings with her model's attacks, Pinch and Slice; her Venomous Mandible (the spider
  template's, Spell4 55328: a 2 s cast, a rectangle 8 m wide and 8 m long in front of her), which
  the recordings show about every 13 s, is cast by this script every `mandible_ms/0` (the first
  `first_mandible_ms/0` after the pull). While she fights she lays an egg where she stands every
  `lay_ms/0` (the first `first_lay_ms/0` after the pull): a Tainted Spider Egg one time in
  `1 / tainted_share/0`, else a Spider Egg. The rectangle of her Venomous Mandible breaks the eggs
  in it, as it hurts players (a recording shows one break a Tainted egg). Her eggs go when she is
  back home at full health, and when she dies; her death tells the spawn point, which fails the
  runs on the plot.
  """
  use BezgelorWorld.Script, creature: [39_823], name: "Anachronondax"

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Eggbeater
  alias BezgelorWorld.Spell.Unit

  @mandibles [55_326, 55_327, 55_328]
  @mandible 55_328

  @doc "Venomous Mandible (Spell4 55326, 55327, 55328: the spider template's three tiers)."
  def mandibles, do: @mandibles

  @doc "The Venomous Mandible she casts: Tier 3 (55328), the 2 s cast the recordings show."
  def mandible, do: @mandible

  @doc "How often she casts it while she fights, and the first time after the pull (ms; recordings: about every 13 s)."
  def mandible_ms, do: 13_000
  def first_mandible_ms, do: 6_000

  @doc "How long between two eggs while she fights (ms, from .. to; recordings: one every 5 to 10 s)."
  def lay_ms, do: {5_000, 9_000}

  @doc "How long after the pull her first egg comes (ms; a recording: about 3 s)."
  def first_lay_ms, do: 3_000

  @doc "The share of her eggs that are Tainted (recordings: mixed, in no visible order)."
  def tainted_share, do: 0.5

  @impl true
  def on_enter_combat(_target, _ctx),
    do: [{:timer, :lay, first_lay_ms()}, {:timer, :mandible, first_mandible_ms()}]

  @impl true
  def on_timer(:lay, _data, ctx) do
    case Context.owner(ctx) do
      %{alive?: true, in_combat?: true, position: position} ->
        egg =
          if :rand.uniform() < tainted_share(),
            do: Eggbeater.tainted_egg(),
            else: Eggbeater.spider_egg()

        {from, to} = lay_ms()

        [
          {:spawn, egg, position,
           keep_height: true,
           level: 1,
           tag: :egg,
           script_data: Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug, :area])},
          {:timer, :lay, Enum.random(from..to)}
        ]

      _ ->
        :ok
    end
  end

  def on_timer(:mandible, _data, ctx) do
    case Context.owner(ctx) do
      %{alive?: true, in_combat?: true} ->
        [{:cast, :self, @mandible, :target}, {:timer, :mandible, mandible_ms()}]

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Venomous Mandible struck: the eggs in its rectangle break.
  @impl true
  def on_cast_completed(spell4_id, _hits, ctx) when spell4_id in @mandibles do
    with %{position: position} = me <- Context.owner(ctx),
         [_ | _] = shapes <- Store.get_spell4_telegraphs(spell4_id) do
      yaw = BezgelorWorld.Scripts.BossKit.yaw(me)
      placed = for td <- shapes, do: Telegraph.new(td, position, yaw, caster_is_player: false)

      for guid <- Context.spawned(ctx, :egg),
          %{alive?: true} = egg <- [Context.creature(ctx, guid)],
          Enum.any?(
            placed,
            &Telegraph.inside?(&1, egg.position, Unit.hit_radius(egg.creature_id))
          ),
          do: {:kill, guid}
    else
      _ -> :ok
    end
  end

  def on_cast_completed(_spell4_id, _hits, _ctx), do: :ok

  @impl true
  def on_reset(_ctx),
    do: [{:cancel_timer, :lay}, {:cancel_timer, :mandible}, {:despawn, {:spawned, :egg}}]

  @impl true
  def on_death(_killer, ctx) do
    [
      {:cancel_timer, :lay},
      {:cancel_timer, :mandible},
      {:despawn, {:spawned, :egg}},
      {:signal, {:creature_id, Eggbeater.spawn_point()}, :fallen,
       %{plot: (Context.spawn_data(ctx) || %{})[:plot]}}
    ]
  end

  @impl true
  def on_unload(_ctx), do: [{:despawn, {:spawned, :egg}}]
end

defmodule BezgelorWorld.Scripts.Housing.SpiderEgg do
  @moduledoc """
  Anachronondax's eggs (`BezgelorWorld.Scripts.Housing.Anachronondax`): a Spider Egg (Creature2 39835)
  broken by a player counts one for that player's Eggbeater, and the first starts it (the recordings:
  the tracker appears at 1/15 as the first egg dies); it never hatches. A Tainted Spider Egg (46800)
  counts nothing; left alone it is gone after `tainted_ms/0`, broken it gives Anachronondax's Brood
  (46812, at the level of the nearest player within the Brood's 6 to 50) or, as often, Squished
  Spider Entrails (46804). Eggs never attack.
  """
  use BezgelorWorld.Script, creature: [39_835, 46_800], name: "SpiderEgg"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Eggbeater

  @doc "How long a Tainted egg no one breaks lasts (ms; a recording: at least about 14 s)."
  def tainted_ms, do: 15_000

  @doc "The share of broken Tainted eggs that give the Brood (the others give the entrails)."
  def brood_share, do: 0.5

  @doc "The Brood's level range (its Creature2 row)."
  def brood_levels, do: 6..50

  @impl true
  def on_load(ctx) do
    rot = if own_id(ctx) == Eggbeater.tainted_egg(), do: [{:timer, :rot, tainted_ms()}], else: []
    [{:set_flags, :self, %{passive: true, stationary: true}}, {:auto_attack, :self, false} | rot]
  end

  @impl true
  def on_timer(:rot, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_death(killer, ctx) do
    egg = own_id(ctx)

    cond do
      egg == Eggbeater.spider_egg() and is_integer(killer) and Context.player(ctx, killer) != nil ->
        start =
          if Context.challenge(ctx, killer, Eggbeater.challenge()) == nil,
            do: [{:challenge, killer, :start, Eggbeater.challenge()}],
            else: []

        start ++ [{:challenge, killer, {:advance, 1}, Eggbeater.challenge()}]

      egg == Eggbeater.tainted_egg() ->
        data = Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug, :area])

        hatch =
          if :rand.uniform() < brood_share() do
            {:spawn, Eggbeater.brood(), :self,
             keep_height: true,
             level: brood_level(ctx),
             aggro: true,
             tag: :brood,
             script_data: data}
          else
            {:spawn, Eggbeater.entrails(), :self,
             keep_height: true, tag: :entrails, script_data: data}
          end

        [hatch]

      true ->
        :ok
    end
  end

  defp brood_level(ctx) do
    nearest =
      case Context.owner(ctx) do
        %{position: position} ->
          ctx
          |> Context.players_in_range(position, 30.0)
          |> Enum.min_by(&Context.distance(&1.position, position), fn -> nil end)

        _ ->
          nil
      end

    Eggbeater.level_in(nearest && nearest.level, brood_levels())
  end

  defp own_id(ctx), do: with(%{creature_id: id} <- Context.owner(ctx), do: id)
end

defmodule BezgelorWorld.Scripts.Housing.SpiderBrood do
  @moduledoc """
  Anachronondax's Brood (Creature2 46812), hatched from a Tainted Spider Egg
  (`BezgelorWorld.Scripts.Housing.SpiderEgg`): it attacks at once, and once it is back where it
  hatched with no one to fight it is gone.
  """
  use BezgelorWorld.Script, creature: [46_812], name: "SpiderBrood"

  @impl true
  def on_reset(_ctx), do: [{:despawn, :self}]
end

defmodule BezgelorWorld.Scripts.Housing.SpiderEntrails do
  @moduledoc """
  Squished Spider Entrails (Creature2 46804), from a Tainted Spider Egg
  (`BezgelorWorld.Scripts.Housing.SpiderEgg`): a pool on the ground for `pool_ms/0`. A player who
  comes within `snare_range/0` of it is snared ("Slowed by sticky spider entrails!", Spell4 45479,
  8 s), again once that has run out while they stay. The snare is the player's own cast: 45479 is a
  spell "for yourself or an ally" whose Snare row aims at its primary target (`Spell.AuraEffects`).
  It cannot be hurt and never attacks.
  """
  use BezgelorWorld.Script, creature: [46_804], name: "SpiderEntrails"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Eggbeater

  @doc "How long the pool lasts (ms; a recording: at least 10 s)."
  def pool_ms, do: 15_000

  @doc "How close to the pool a player is snared (m; its model, at scale 1.6, is about this wide)."
  def snare_range, do: 2.5

  @doc "How long the snare lasts (ms; Spell4 45479's CCStateSet)."
  def snare_ms, do: 8_000

  @doc "How often the pool looks for players in it (ms)."
  def watch_ms, do: 500

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
       {:auto_attack, :self, false},
       {:timer, :gone, pool_ms()},
       {:timer, :watch, watch_ms()}
     ], %{snared: %{}}}
  end

  @impl true
  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]

  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    now = Context.now(ctx)

    players =
      case Context.owner(ctx) do
        %{position: position} -> Context.players_in_range(ctx, position, snare_range())
        _ -> []
      end

    fresh = for %{guid: p} <- players, Map.get(s.snared, p) == nil or now >= s.snared[p], do: p

    {for(p <- fresh, do: {:apply_aura, p, Eggbeater.snare()}) ++ [{:timer, :watch, watch_ms()}],
     %{s | snared: Enum.reduce(fresh, s.snared, &Map.put(&2, &1, now + snare_ms()))}}
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
