defmodule BezgelorWorld.Scripts.Datascape.WaterFire do
  @moduledoc """
  Hydroflux with Pyrobane (Datascape, an elemental pair): what the two do together. Hydroflux's script
  (`Datascape.ElementalGuardian`) runs it, while both are alive. Research: `docs/raids/datascape.md` ("6. Elemental Pairs").

    * **Drenched and Engulfed**: every 4 s whoever is within 60 m of Hydroflux gets a stack of Drenched (52874, 30 s) and
      whoever is within 60 m of Pyrobane one of Engulfed (52876, 30 s), each with a hit that grows with the stacks (73250,
      73249) (derived: the rows of their auras 73201 and 52978). The fourteenth stack of either loses **Heat Transfer** (2510;
      derived: prerequisites 30595 and 30596 of the two).
    * **Bombs**, every 30 s (reference: RaidCore `EpFireWater.lua`): Hydroflux puts a Frost Bomb (75058) on four random players
      within 40 m of him and Pyrobane a Fire Bomb (75059) on four others, none of them a tank or entombed (derived: 52975, 52976 and
      their target rows). A Frost Bomb takes Engulfed off its bearer and a Fire Bomb Drenched (derived). Two bearers of
      different bombs who come within 3.5 m of each other are both rid of them (derived: 52977, 52982, 52984). A bomb still there after
      10 s kills its bearer (63221, 53000: five times the maximum health; derived).
    * **Ice Tomb**, after 26 s and then every 15 s (reference: RaidCore): an Ice Tomb (64790) comes up near Hydroflux and
      holds the two players farthest from it, within 40 m, who carry no bomb and are no tank (derived: 74344; that it is this
      one of the spell's three tiers is a guess): tied to it and unable to act, they lose a twentieth of their health every
      second (74326, 20 s). Its end frees them. A hit of an Engulfed player melts a twentieth of it (74327, a Proc row of
      Engulfed: derived).

  Chosen (docs/design/designed-values.md, "Datascape"): where a tomb comes up, and that all of it ends with the first of the two.
  """

  require Logger

  alias BezgelorWorld.Script.Context

  @pyrobane 30_503

  @drenched 52_874
  @engulfed 52_876
  @drenched_hit 73_250
  @engulfed_hit 73_249
  @aura_ms 4_000
  @aura_range 60.0

  # The stack that loses Heat Transfer.
  @too_many 14
  @heat_transfer 2510

  @frost_bomb 75_058
  @fire_bomb 75_059
  @explosion %{frost: 63_221, fire: 53_000}
  @bomb_spell %{frost: @frost_bomb, fire: @fire_bomb}
  @first_bombs_ms 30_000
  @bombs_ms 30_000
  @fuse_ms 10_000
  @bombed 4
  @pick_range 40.0
  @pair_off 3.5

  @tomb 64_790
  @entombed 74_326
  @first_tomb_ms 26_000
  @tomb_ms 15_000
  @entombed_ms 20_000
  @held 2
  # designed: how far from Hydroflux a tomb comes up (m)
  @tomb_away 8.0

  # (what the script casts beside the two's own casts: neither turns them nor ends those)
  @beside [keep_rotation: true, keep_cast: true]

  @doc "The state while nothing of it is under way."
  def new, do: %{bombs: %{}, tombs: %{}, lost: false}

  @doc "The timers of the pull."
  def start,
    do: [
      {:timer, {:water_fire, :auras}, @aura_ms},
      {:timer, {:water_fire, :bombs}, @first_bombs_ms},
      {:timer, {:water_fire, :tomb}, @first_tomb_ms}
    ]

  @doc "A timer of its own (`{:water_fire, name}`): `{actions, state}`, `s` being what `new/0` gave."
  def timer(name, ctx, s) do
    case pair(ctx) do
      {_water, _fire} = pair -> timer(name, pair, ctx, s)
      nil -> over(s)
    end
  end

  # -- Drenched and Engulfed ---------------------------------------------------------------

  defp timer(:auras, {water, fire}, ctx, s) do
    {lost?, lose} = heat_transfer(ctx, s.lost)

    {lose ++
       aura(ctx, water, @drenched, @drenched_hit) ++
       aura(ctx, fire, @engulfed, @engulfed_hit) ++
       [{:timer, {:water_fire, :auras}, @aura_ms}], %{s | lost: lost?}}
  end

  # -- the bombs ---------------------------------------------------------------------------

  defp timer(:bombs, {water, fire} = pair, ctx, s) do
    able = able(ctx, pair, s)
    frost = pick(able, water, @bombed)
    fiery = able |> Enum.reject(&(&1.guid in frost)) |> pick(fire, @bombed)
    until = Context.now(ctx) + @fuse_ms

    Logger.info(
      "[Script] Elemental Pairs: #{length(frost)} frost and #{length(fiery)} fire bombs",
      zone_id: ctx.world_id
    )

    bombs =
      Map.merge(
        Map.new(frost, &{&1, {:frost, until}}),
        Map.new(fiery, &{&1, {:fire, until}})
      )

    {bomb(water, :frost, frost) ++
       bomb(fire, :fire, fiery) ++
       [
         {:timer, {:water_fire, :explode}, @fuse_ms},
         {:timer, {:water_fire, :bombs}, @bombs_ms}
       ], %{s | bombs: bombs}}
  end

  defp timer(:explode, {water, fire}, ctx, s) do
    actions =
      for {guid, {kind, _until}} <- s.bombs,
          match?(%{alive?: true}, Context.player(ctx, guid)),
          do: cast(if(kind == :frost, do: water, else: fire), @explosion[kind], guid)

    {actions, %{s | bombs: %{}}}
  end

  # -- the ice tomb ------------------------------------------------------------------------

  defp timer(:tomb, {water, _fire} = pair, ctx, s) do
    at = beside(water.position)

    held =
      ctx
      |> able(pair, s)
      |> Enum.map(&{Context.distance(&1.position, at), &1.guid})
      |> Enum.filter(&(elem(&1, 0) <= @pick_range))
      |> Enum.sort(:desc)
      |> Enum.take(@held)
      |> Enum.map(&elem(&1, 1))

    again = {:timer, {:water_fire, :tomb}, @tomb_ms}

    if held == [] do
      {[again], s}
    else
      tag = {:ice_tomb, System.unique_integer([:positive])}

      {[
         {:spawn, @tomb, at, tag: tag, level: 50, faction: water.faction, experience: false},
         {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, never_fights: true}},
         {:auto_attack, {:spawned, tag}, false}
       ] ++
         for(guid <- held, do: {:cast, {:spawned, tag}, @entombed, guid}) ++
         [{:timer, {:water_fire, {:melted, tag}}, @entombed_ms}, again],
       put_in(s, [:tombs, tag], held)}
    end
  end

  defp timer({:melted, tag}, _pair, _ctx, s) do
    {held, tombs} = Map.pop(s.tombs, tag, [])
    {free(held) ++ [{:despawn, {:spawned, tag}}], %{s | tombs: tombs}}
  end

  # -- between the timers ------------------------------------------------------------------

  @doc "Bearers of different bombs who meet, and tombs that were broken: `{actions, state}`, or nil when nothing changed."
  def tick(_ctx, %{bombs: bombs, tombs: tombs}) when bombs == %{} and tombs == %{}, do: nil

  def tick(ctx, s) do
    {met, bombs} = meet(ctx, s.bombs)
    {broken, tombs} = Enum.split_with(s.tombs, fn {tag, _} -> not standing?(ctx, tag) end)

    if met == [] and broken == [] do
      nil
    else
      {Enum.flat_map(met, fn {guid, kind} -> [{:remove_aura, guid, @bomb_spell[kind]}] end) ++
         Enum.flat_map(broken, fn {_tag, held} -> free(held) end),
       %{s | bombs: bombs, tombs: Map.new(tombs)}}
    end
  end

  defp meet(_ctx, bombs) when bombs == %{}, do: {[], bombs}

  defp meet(ctx, bombs) do
    at =
      for {guid, {kind, _}} <- bombs,
          %{alive?: true, position: position} <- [Context.player(ctx, guid)],
          do: {guid, kind, position}

    {met, _} =
      for {frost, :frost, here} <- at, reduce: {[], for({g, :fire, p} <- at, do: {g, p})} do
        {met, fiery} ->
          case Enum.find(fiery, fn {_, there} -> Context.distance(here, there) <= @pair_off end) do
            nil -> {met, fiery}
            {fire, _} = one -> {[{frost, :frost}, {fire, :fire} | met], List.delete(fiery, one)}
          end
      end

    {met, Map.drop(bombs, Enum.map(met, &elem(&1, 0)))}
  end

  defp standing?(ctx, tag) do
    Enum.any?(
      Context.spawned(ctx, tag),
      &match?(%{alive?: true}, Context.creature(ctx, &1))
    )
  end

  @doc "The end of it: nobody is left with a bomb or in a tomb. `{actions, state}`."
  def over(s) do
    actions =
      for({guid, {kind, _}} <- s.bombs, do: {:remove_aura, guid, @bomb_spell[kind]}) ++
        Enum.flat_map(s.tombs, fn {tag, held} ->
          free(held) ++ [{:despawn, {:spawned, tag}}]
        end)

    {actions, %{s | bombs: %{}, tombs: %{}}}
  end

  # -- who and how -------------------------------------------------------------------------

  # The two, both alive, or nil.
  defp pair(ctx) do
    with %{alive?: true} = water <- Context.owner(ctx),
         %{partner_id: partner, phase: phase} when phase != nil and is_integer(partner) <-
           Context.state(ctx),
         %{alive?: true, creature_id: @pyrobane} = fire <- Context.creature(ctx, partner) do
      {water, fire}
    else
      _ -> nil
    end
  end

  # Who can get a bomb or a tomb: not the two tanks, nobody who has one.
  defp able(ctx, {water, fire}, s) do
    tanks = for g <- [water.guid, fire.guid], [{top, _} | _] <- [Context.threat(ctx, g)], do: top
    taken = tanks ++ Map.keys(s.bombs) ++ List.flatten(Map.values(s.tombs))

    ctx
    |> Context.reached(Context.players(ctx))
    |> Enum.filter(&(&1.alive? and &1.guid not in taken))
  end

  defp pick(players, boss, n) do
    players
    |> Enum.filter(&(Context.distance(&1.position, boss.position) <= @pick_range))
    |> Enum.take_random(n)
    |> Enum.map(& &1.guid)
  end

  defp aura(ctx, boss, stack, hit) do
    for player <- Context.reached(ctx, Context.players_in_range(ctx, boss.position, @aura_range)),
        spell <- [stack, hit],
        do: cast(boss, spell, player.guid)
  end

  defp heat_transfer(_ctx, true), do: {true, []}

  defp heat_transfer(ctx, false) do
    if Enum.any?(Context.players(ctx), fn %{guid: guid} ->
         Enum.any?([@drenched, @engulfed], &(Context.stacks(ctx, guid, &1) >= @too_many))
       end),
       do:
         {true,
          [
            {:signal, :map, :challenge_failed,
             %{objective: @heat_transfer, why: "a player had #{@too_many} stacks"}}
          ]},
       else: {false, []}
  end

  defp bomb(boss, kind, guids) do
    for guid <- guids,
        do:
          {:cast, boss.guid, @bomb_spell[kind], guid,
           [{:skip_proxies, [@explosion[kind]]} | @beside]}
  end

  defp cast(boss, spell, guid), do: {:cast, boss.guid, spell, guid, @beside}

  defp free(guids), do: for(guid <- guids, do: {:remove_aura, guid, @entombed})

  defp beside({x, y, z}) do
    turn = :rand.uniform() * 2 * :math.pi()
    {x + @tomb_away * :math.cos(turn), y, z + @tomb_away * :math.sin(turn)}
  end
end
