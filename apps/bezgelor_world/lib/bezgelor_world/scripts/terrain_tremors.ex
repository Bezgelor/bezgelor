defmodule BezgelorWorld.Scripts.TerrainTremors do
  @moduledoc """
  The holes of the Harrowing Heights, Blighthaven, and the Grimwort that a Terrain Tremor lures out of them:
  "Perfect Blemishes" (Dominion 9002, GitHub #3428) and its Exile twin "Components for Life" (8994).

  A recording of the live game shows the Dominion's (https://www.youtube.com/watch?v=xZeLIMBL320&t=6770, three holes),
  and the client has the units and the spells, all named after the Exiles' quest:

    * a hole (Creature2 52619) is used with a window of two taps (Spell4 55052, ClientSideInteraction 971);
    * done right, a Terrain Tremor (52628) comes out of the ground there and opens (its Creature2ActionSet 2906: 0.7 s, 0.5 s
      and 3.9 s). Done wrong, one that breaks (52695, "Failed");
    * 3.7 s later two Grimwort Parasites (53452) go for the player, who has Living Grounds, Stage 1 (55075) for its 6 s;
    * then the ground under the player opens: Stage 2 (55076), a circle of 3 m, 1.5 s, which hurts who is still in it and holds
      them for 3 s. The invisible "Grimwort - Base" (52631) casts it;
    * a Grimwort (52647) comes up in the circle for the 60 s of Stage 3 (55146). It does not fight. Its samples are what
      the quest wants (`BezgelorWorld.Quest.KillDrops`).

  The hole is in use for the 10 s of 55052's SetBusy row. Then the Tremor is gone, and the hole too: in the recording the
  second one is not back after 19 s. Designed (docs/design/designed-values.md, "Terrain Tremors"): when it comes back, what
  a failed one does, how long parasites nobody fights stay, and that Stage 2's own Grimwort of 3 s, for each player it
  hits, is left out, as the one of Stage 3 stands there.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Script.Context

  @hole 52_619
  @tremor 52_628
  @broken_tremor 52_695
  @base 52_631
  @parasite 53_452
  @living_grounds 55_075

  @opens_ms 3_700
  @grows_ms 6_000
  @in_use_ms 10_000
  @back_ms 60_000
  @parasites 2
  @parasites_stay_ms 60_000
  # EntityType Simple, the CreationTypeEnum of the hole and the Tremors.
  @simple 10
  # Where the parasites land beside the Tremor (m).
  @beside 2.0

  @doc "The creature of a hole."
  def hole, do: @hole

  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @hole} = hole, :activate, ctx) do
    use = {player, hole.guid, Context.now(ctx)}

    deploy(hole, @tremor, ctx, fn ->
      [
        {:keep_used, player, hole.guid},
        {:timer, {:opens, use}, @opens_ms, hole.position},
        {:timer, {:spent, hole.guid}, @in_use_ms, hole.position}
      ]
    end)
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # From `Hole`: only a unit's own script hears that its window failed.
  @impl true
  def on_signal(:tremor_failed, hole, ctx),
    do:
      deploy(hole, @broken_tremor, ctx, fn ->
        [{:timer, {:free, hole.guid}, @in_use_ms, hole.position}]
      end)

  def on_signal(_name, _data, _ctx), do: :ok

  @doc "Is a hole's press refused before its cast? While a Tremor stands in it, also a broken one, it answers nobody."
  def refuses_unit?(_player, unit, in_use), do: MapSet.member?(in_use, unit)

  # One Tremor at a time in a hole.
  defp deploy(hole, tremor, ctx, more) do
    in_use = Context.state(ctx)

    if MapSet.member?(in_use, hole.guid) do
      :ok
    else
      {[
         {:spawn, tremor, hole.position,
          %{tag: {:tremor, hole.position}, birth: true, entity_type: @simple}},
         in_use(hole.guid, true) | more.()
       ], MapSet.put(in_use, hole.guid)}
    end
  end

  @impl true
  def on_timer({:opens, {player, _hole, _at} = use}, at, ctx) do
    case Context.player(ctx, player) do
      %{alive?: true} ->
        tag = {:parasites, at}

        [
          {:spawn, @parasite, {:around, {:spawned, {:tremor, at}}, @beside},
           %{tag: tag, count: @parasites, ground: true}},
          {:engage, {:spawned, tag}, player},
          {:timer, {:idle, use}, @parasites_stay_ms, tag},
          {:visual, player, @living_grounds, as_target: @grows_ms},
          {:timer, {:grows, use}, @grows_ms}
        ]

      _ ->
        :ok
    end
  end

  # (The Base casts Stage 2 by itself: `Base`.)
  def on_timer({:grows, {player, _hole, _at}}, _data, ctx) do
    case Context.player(ctx, player) do
      %{alive?: true, position: at} -> [{:spawn, @base, at, %{}}]
      _ -> :ok
    end
  end

  def on_timer({:idle, _use} = name, tag, ctx) do
    living =
      for guid <- Context.spawned(ctx, tag),
          %{alive?: true} = unit <- [Context.creature(ctx, guid)],
          do: unit

    cond do
      living == [] -> :ok
      Enum.any?(living, & &1.in_combat?) -> [{:timer, name, @parasites_stay_ms, tag}]
      true -> for unit <- living, do: {:despawn, unit.guid}
    end
  end

  def on_timer({:spent, hole}, at, ctx) do
    {[
       {:despawn, {:spawned, {:tremor, at}}},
       {:despawn, hole},
       {:timer, {:back, hole}, @back_ms - @in_use_ms, at}
     ], MapSet.delete(Context.state(ctx), hole)}
  end

  def on_timer({:free, hole}, at, ctx),
    do:
      {[{:despawn, {:spawned, {:tremor, at}}}, in_use(hole, false)],
       MapSet.delete(Context.state(ctx), hole)}

  def on_timer({:back, _hole}, at, _ctx), do: [{:spawn, @hole, at, %{entity_type: @simple}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp in_use(hole, used?),
    do: {:packet, :players, %ServerUnitInUse{unit_id: hole, in_use: used?}}
end

defmodule BezgelorWorld.Scripts.TerrainTremors.Hole do
  @moduledoc "A hole of `BezgelorWorld.Scripts.TerrainTremors` tells the map's script when a player's taps went wrong."
  use BezgelorWorld.Script, creature: [52_619]

  @impl true
  def on_interaction_failed(_player, hole, _spell4_id, _ctx),
    do: [{:signal, :map, :tremor_failed, Map.take(hole, [:guid, :position])}]
end

defmodule BezgelorWorld.Scripts.TerrainTremors.Base do
  @moduledoc """
  The invisible "Grimwort - Base" of `BezgelorWorld.Scripts.TerrainTremors`: it casts Living Grounds, Stage 2, where it
  stands, and the Grimwort comes up there as the cast lands.
  """
  use BezgelorWorld.Script, creature: [52_631]

  @grimwort 52_647
  @living_grounds 55_076
  @grimwort_stays_ms 60_000

  @impl true
  def on_load(_ctx) do
    {[
       # Nothing to fight or hit: it is only the ground the Grimwort grows from.
       {:set_flags, :self,
        %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
       {:cast, :self, @living_grounds, :self}
     ], nil}
  end

  @impl true
  def on_spell_hit(@living_grounds, _hit, _ctx) do
    [
      {:spawn, @grimwort, :self, %{tag: :grimwort, loot: true, birth: true}},
      {:set_flags, {:spawned, :grimwort}, %{passive: true, stationary: true}},
      {:auto_attack, {:spawned, :grimwort}, false},
      {:timer, :withers, @grimwort_stays_ms}
    ]
  end

  def on_spell_hit(_spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_timer(:withers, _data, _ctx), do: [{:despawn, {:spawned, :grimwort}}, {:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end
