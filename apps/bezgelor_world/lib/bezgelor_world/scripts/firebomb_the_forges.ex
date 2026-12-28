defmodule BezgelorWorld.Scripts.FirebombTheForges do
  @moduledoc """
  "Firebomb the Forges" (7911, Wilderrun, Kel Ulgar; GitHub #3054): four Timed Explosives planted on the Kel Ulgar Forges,
  each of which blows its forge up.

  A recording of the live game (https://www.youtube.com/watch?v=TgZX9iYvPZw&t=630, three more at 667, 737 and 778 s) has,
  at each forge:

    * the red target sign on the hood (Creature2 38957 "Plant Timed Explosive", placed by `designed_spawns.json`), which
      goes as the 2 s cast ends, when the visible step (14310) counts;
    * in its place the bomb (Creature2 38052 "Timed Explosive", tagged with this quest), tilted as the hood is, and the
      growing red circle of its "Timed Explosive Detonation" (Spell4 41142: 3 s cast, a 12 m circle);
    * 3 s later the explosion. The bomb goes, who stands in the circle is knocked down, then
      disoriented (its two CCStateSet rows; it has no damage row), and the hidden step 14311 "Invisible Script checklist
      for Forge destroyed state" counts the forge: after the fourth the quest is done and the datachron offers the hand-in.

  14311 is a checklist: the client draws a forge blown up (Creature2 38061, `prerequisiteIdPriority00` 15935) for the
  player whose bit of it is set, and every forge once the quest is Achieved or Completed. So each player sees the forges
  they blew up themselves, and another player's stay whole for them.

  An explosion the player was not there for (they left Kel Ulgar or the game within its 3 s) leaves 14311 behind:
  what is missing is made up for when they next enter a zone of world 22. A made-up explosion names no forge, so none
  looks destroyed for it until the quest is Achieved. That is ours.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @quest 7911
  @accepted 1
  @sign 38_957
  @forge 38_061
  @bomb 38_052
  @detonation 41_142
  @destroyed 14_311

  # The cast time of 41142.
  @fuse_ms 3_000
  # The bomb leaves the players' view this long after its blast begins. Its own DespawnUnit waits for the end of its cast,
  # which lasts until who was knocked down is over it (4 s): in the client the bomb lay there unharmed until then.
  # The client draws the blast on the bomb: gone after 0.6 s, it took the blast with it.
  @blast_ms 1_100

  # A sign lies at most 17 m from the middle of its forge, and the forges stand 36 m apart and more.
  @reach 20.0

  @impl true
  def on_load(_ctx), do: {[], %{fuses: %{}}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @sign} = sign, :activate, ctx) do
    # (the step has counted the use by now; a second press of a used sign counts nothing, so it brings no bomb)
    if unexploded(ctx, player) > 0, do: plant(ctx, player, sign), else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:explosion, _, _}, %{player: player, at: at}, ctx) do
    actions = for %{guid: forge} <- List.wrap(forge_at(ctx, at)), do: {:use_unit, player, forge}
    {actions, burning(ctx, player, -1)}
  end

  def on_timer({:gone, _, _}, tag, _ctx), do: [{:hide_from, :players, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_enter_zone(%{guid: player}, _world_zone_id, ctx) do
    case unexploded(ctx, player) do
      missed when missed > 0 -> [{:advance_objective, player, @destroyed, missed}]
      _ -> :ok
    end
  end

  defp plant(ctx, player, sign) do
    {yaw, pitch, roll} = sign.rotation
    tag = {:bomb, player, sign.guid}

    {[
       {:spawn, @bomb, sign.position,
        tag: tag, yaw: yaw, pitch: pitch, roll: roll, keep_height: true},
       # (a creature's telegraphed cast sets it upright otherwise)
       {:set_flags, {:spawned, tag}, %{fixed_facing: true, invulnerable: true, passive: true}},
       {:cast, {:spawned, tag}, @detonation, :self},
       {:timer, {:explosion, player, sign.guid}, @fuse_ms, %{player: player, at: sign.position}},
       {:timer, {:gone, player, sign.guid}, @fuse_ms + @blast_ms, tag}
     ], burning(ctx, player, 1)}
  end

  # How many explosives the player has planted that neither blew a forge up nor have a fuse burning.
  defp unexploded(ctx, player) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         [planted, destroyed | _] <- Context.quest_objectives(ctx, player, @quest) do
      planted - destroyed - Map.get(Context.state(ctx).fuses, player, 0)
    else
      _ -> 0
    end
  end

  # The forge a sign at `at` lies on.
  defp forge_at(ctx, at) do
    ctx
    |> Context.creatures(@forge)
    |> Enum.filter(&(Context.distance(&1.position, at) <= @reach))
    |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
  end

  # The state with `change` more fuses burning for the player.
  defp burning(ctx, player, change) do
    state = Context.state(ctx)
    count = Map.get(state.fuses, player, 0) + change

    %{
      state
      | fuses:
          if(count > 0,
            do: Map.put(state.fuses, player, count),
            else: Map.delete(state.fuses, player)
          )
    }
  end
end
