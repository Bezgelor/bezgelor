defmodule BezgelorWorld.Scripts.BuriedShinies do
  @moduledoc """
  "Buried Shinies! Exploding Mines!" (7149, Malgrave, the Volatile Field, both factions): what a Dirt Pile (34794) hides.

  The pile's activate spell (38904, "Searching Dirt Pile - Activate - Spawn Loot Chest", 2 s) has an Activate and a
  DespawnUnit effect (500 ms later) and nothing that names what comes up. A retail recording of the whole quest shows it
  (https://www.youtube.com/watch?v=hT6By_uK4Sc&t=1200): as the dig ends, either a Darkspur Treasure (34870) stands in the
  pile, which the player then takes for one piece, or a Venomtip Lootback (58268) bursts out of it and attacks, whose
  loot held two. Digging alone counted nothing (`Quest.ObjectiveRules`); the step's TargetGroup 8664 names all three.
  Of nine digs one brought the Lootback. The burst of sand is the client's own (Creature2ActionSet 1098, "Dirt Splash World
  Unit - On Birth"), which it plays for a unit created with `birth: true`.

  Designed (docs/design/designed-values.md, "The Volatile Field"): the chance of a Lootback, how long a treasure
  nobody takes and a Lootback nobody fights stay, and that both are there for everybody.

  The mines round the piles are `BezgelorWorld.Zone.Hazards`' (34807).
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Script.Context

  @quest 7149
  @accepted 1
  @pile 34_794
  @treasure 34_870
  @lootback 58_268

  # One dig in this many brings the Lootback.
  @lootback_in 9
  # Less than the shortest time until the pile is back (45 s, `Zone.Respawn`).
  @treasure_ms 40_000
  @lootback_ms 60_000
  # From the burst of sand to the fight in the recording. (A fight at once would also cut the burst off.)
  @out_ms 1_000

  @doc "The unit a dig uncovers. `random` is `fn n -> 1..n end` (`:rand.uniform/1`)."
  @spec uncovered((pos_integer() -> pos_integer())) :: pos_integer()
  def uncovered(random \\ &:rand.uniform/1),
    do: if(random.(@lootback_in) == 1, do: @lootback, else: @treasure)

  @doc "How long a treasure nobody takes stays (ms)."
  def treasure_ms, do: @treasure_ms

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @pile} = pile, :activate, ctx) do
    if Context.quest_state(ctx, guid, @quest) == @accepted,
      do: dig(uncovered(), guid, pile, ctx),
      else: :ok
  end

  # (Taken: gone for everybody. Its count runs before this hook and may have ended the quest's step, so the record of
  # the use is asked, not the quest's state.)
  def on_activate(%{guid: guid}, %{creature_id: @treasure} = treasure, :activate, ctx) do
    if Context.quest_unit_counted?(ctx, guid, treasure.guid),
      do: [{:despawn, treasure.guid}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:treasure, _pile} = tag, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:out, pile}, player, _ctx) do
    lootback = {:spawned, {:lootback, pile}}
    [{:clear_flags, lootback, [:passive]}, {:engage, lootback, player}]
  end

  def on_timer({:lootback, _pile} = tag, _data, ctx) do
    living =
      for guid <- Context.spawned(ctx, tag),
          %{alive?: true} = one <- [Context.creature(ctx, guid)],
          do: one

    {fighting, idle} = Enum.split_with(living, & &1.in_combat?)

    for(one <- idle, do: {:despawn, one.guid}) ++
      if(fighting == [], do: [], else: [{:timer, tag, @lootback_ms}])
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @doc false
  # The tag and the timer carry the pile's unit id, which a respawn keeps: as many of them as there are piles.
  def dig(@lootback, player, pile, _ctx) do
    tag = {:lootback, pile.guid}

    [
      {:spawn, @lootback, pile.position, %{tag: tag, yaw: yaw(pile), birth: true}},
      {:set_flags, {:spawned, tag}, %{passive: true}},
      {:timer, {:out, pile.guid}, @out_ms, player},
      {:timer, tag, @lootback_ms}
    ]
  end

  def dig(@treasure, _player, pile, _ctx) do
    tag = {:treasure, pile.guid}
    [{:spawn, @treasure, pile.position, %{tag: tag, yaw: yaw(pile)}}, {:timer, tag, @treasure_ms}]
  end

  defp yaw(%{rotation: {yaw, _, _}}), do: yaw
end
