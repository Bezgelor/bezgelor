defmodule BezgelorWorld.Scripts.Expedition do
  @moduledoc """
  What the expedition scripts have in common (the instanced shiphands run by
  the group finder: Evil from the Ether, Outpost M-13).

  NexusForever's expedition scripts are an `EventBaseContentMapScript` each:
  create the map's public event on load, put every player on its team, finish
  the match when the event finishes. All the gameplay is the event's
  objectives and the spawns of its phases (`entity_event.phase`). Here that is

    * the **event definition** (`public_event_definitions.json`): its order,
      which creature completes which objective, and which `phase_on` begins
      when (`BezgelorWorld.PublicEvent`);
    * the instance document's **spawns** (`BezgelorData.Instances`), each with
      the phase it appears in;
    * an **event script** (this module's `phase_actions/2`): when the event
      begins phase N, spawn phase N's creatures as the capture had them
      (entity type, display, faction, and the map prop a door stands for), and
      open the doors among them;
    * a **map script** that starts the event on load and reports its end to
      the group finder (`{:match, :finish, result}`).
  """

  alias BezgelorData.Instances

  @doc """
  The actions that bring phase `phase` of the instance of `world_id` into the
  world: one spawn per capture entity of that phase (at the instance's
  creature level), and opening of the doors among them (they are spawned
  open: designed, so no door can lock a group in; the capture says nothing
  about how the retail doors worked).

  A spawn that `replaces` a creature takes that creature's part: the client has
  a Creature2 for each part of one person (Captain Hugo who is talked to at the
  door and Captain Hugo at the ship, a captive and the same person freed), so
  the one it names leaves as the phase begins and one person never stands in
  two places.
  """
  @spec phase_actions(non_neg_integer(), non_neg_integer(), :normal | :veteran) :: [tuple()]
  def phase_actions(world_id, phase, difficulty \\ :normal) do
    doc = Instances.for_world(world_id)
    level_key = if difficulty == :veteran, do: "veteran_creature_level", else: "normal_creature_level"
    level = get_in(doc || %{}, ["level", level_key]) || get_in(doc || %{}, ["level", "normal_creature_level"])
    spawns = Instances.phase_spawns(doc, difficulty, phase)

    spawn_actions =
      for s <- spawns do
        opts =
          %{yaw: s.yaw, entity_type: s.entity_type || 0, tag: if(s.entity_type == 4, do: :doors, else: :"phase_#{phase}")}
          |> put_unless_nil(:display_info, s.display_info)
          |> put_unless_nil(:outfit_info, s.outfit_info)
          |> put_unless_nil(:faction, s.faction1)
          # a spawn's own level wins over the instance's (Fragment Zero's eggs: Creature2 level 1), as in the
          # standing spawns (Zone.InstanceHooks.spawn_def/2)
          |> put_unless_nil(:level, s.level || level)
          |> put_unless_nil(:quest_checklist_idx, Map.get(s, :quest_checklist_idx))
          # (a console on a wall, sent at its own height: the client would set it on the floor)
          |> then(&if(s.keep_height, do: Map.put(&1, :keep_height, true), else: &1))
          # A door drawn over a door prop of the client's map is bound to it (ActivePropId): the client
          # keeps an unbound prop shut whatever the unit says.
          |> put_unless_nil(:active_prop_id, s.active_prop_id)
          |> put_unless_nil(:stand_state, Map.get(s, :stand_state))
          |> put_unless_nil(:pitch, if(Map.get(s, :pitch, 0.0) != 0.0, do: s.pitch))
          |> put_unless_nil(:roll, if(Map.get(s, :roll, 0.0) != 0.0, do: s.roll))

        {:spawn, s.creature_id, s.position, opts}
      end

    replaced =
      for id <- spawns |> Enum.map(& &1.replaces) |> Enum.uniq(),
          is_integer(id),
          do: {:despawn, {:creature_id, id}}

    if Enum.any?(spawns, &(&1.entity_type == 4)),
      do: replaced ++ spawn_actions ++ [{:door, {:spawned, :doors}, :open}],
      else: replaced ++ spawn_actions
  end

  @doc """
  The difficulty of the run a script is in (`:normal` or `:veteran`, Prime included): what `phase_actions/3`
  must be given, or a veteran run gets the normal creatures and their level.
  """
  @spec difficulty(BezgelorWorld.Script.Context.t() | map()) :: :normal | :veteran
  def difficulty(ctx) do
    instance = BezgelorWorld.Script.Context.instance(ctx)
    if ((instance && instance[:difficulty]) || 0) == 1, do: :veteran, else: :normal
  end

  @doc """
  The level the creatures of `world_id` have in this run (the instance document's, by difficulty): for the
  creatures a script brings in itself, so that a veteran run has none of the normal level.
  """
  @spec creature_level(non_neg_integer(), BezgelorWorld.Script.Context.t() | map()) ::
          pos_integer() | nil
  def creature_level(world_id, ctx) do
    levels = (Instances.for_world(world_id) || %{})["level"] || %{}

    if(difficulty(ctx) == :veteran, do: levels["veteran_creature_level"]) ||
      levels["normal_creature_level"]
  end

  @doc "The position of the first spawn of a creature in a phase (where a script puts something related)."
  @spec position_of(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: {float(), float(), float()} | nil
  def position_of(world_id, phase, creature_id) do
    world_id
    |> Instances.for_world()
    |> Instances.phase_spawns(:normal, phase)
    |> Enum.find_value(&if(&1.creature_id == creature_id, do: &1.position))
  end

  defp put_unless_nil(map, _key, nil), do: map
  defp put_unless_nil(map, key, value), do: Map.put(map, key, value)
end
