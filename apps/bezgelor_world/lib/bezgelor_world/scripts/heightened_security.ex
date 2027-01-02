defmodule BezgelorWorld.Scripts.HeightenedSecurity do
  @moduledoc """
  The Lightreach Defense Turrets (Creature2 30470) of "Heightened Security" (Quest2 6607, Dominion, Ellevar; GitHub
  #4983). A turret is started with a window of two taps (Spell4 34282, ClientSideInteraction 330). The patch notes of
  2014-07-01 tell what a failed one did: "The player can no longer farm the dagun that are spawned when failing the CSI
  connected to the turrets."

  The client has the units and the spell, both named after the quest:

    * Highland Stalker 52559, "Ellevar - T1E1 Q6607 - D2 cluster", is hostile to players, where the Dagun of the fields
      are neutral, and counts for the quest's kill step (TargetGroup 7541) as they do;
    * Turret Shock 51602, "Ellevar - Q6607 - Turret Shock", knocks its target down for 3 s and does no damage.

  So a failed window brings three Stalkers in front of the turret, who attack the player, and the turret knocks each of
  them down once. They come only while the player's kill step is open, and not while the player's last ones at this
  turret live. A passed window and a closed one bring nobody. The groups are each player's own, their units are seen and
  fought by everybody.

  No recording shows them: the number, the places, the times and whom the turret shocks are designed
  (docs/design/designed-values.md, "The turrets of Heightened Security").
  """
  use BezgelorWorld.Script, creature: 30_470

  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @quest 6607
  # "Dagun killed" (QuestObjective 10279), by its index.
  @kill_step 1
  @stalker 52_559
  @turret_shock 51_602

  # Three in a row, this far in front of the turret and this far apart (m).
  @ahead 12.0
  @beside [-4.0, 0.0, 4.0]
  @first_shock_ms 2_000
  @next_shock_ms 4_000
  @look_ms 10_000

  @impl true
  def on_interaction_failed(%{guid: player}, _turret, _spell4_id, ctx) do
    with %{} = turret <- owner(ctx),
         %QuestLog{} = log <- Context.quest_log(ctx, player),
         true <- QuestLog.objective_active?(log, @quest, @kill_step),
         [] <- living(ctx, player) do
      tag = {:dagun, player}

      spawns =
        for {at, yaw} <- places(turret),
            do:
              {:spawn, @stalker, at,
               %{
                 tag: tag,
                 yaw: yaw,
                 ground: true,
                 level: CreatureProperties.level(@stalker),
                 # (its own row's; a creature script's spawn has none otherwise)
                 loot: true
               }}

      spawns ++
        [
          {:engage, {:spawned, tag}, player},
          {:timer, {:shock, player}, @first_shock_ms, []},
          {:timer, {:look, player}, @look_ms}
        ]
    else
      _ -> :ok
    end
  end

  # `shocked`: those the turret has knocked down already.
  @impl true
  def on_timer({:shock, player} = name, shocked, ctx) do
    turret = owner(ctx)
    fighting = for unit <- living(ctx, player), unit.in_combat?, unit.guid not in shocked, do: unit

    if turret == nil or fighting == [] do
      :ok
    else
      %{guid: guid} = Enum.min_by(fighting, &Context.distance(&1.position, turret.position))

      [
        # (the turret is a prop of the map and does not turn)
        {:cast, :self, @turret_shock, guid, [keep_rotation: true]},
        {:timer, name, @next_shock_ms, [guid | shocked]}
      ]
    end
  end

  # The player is dead, gone or out of reach, and nobody else fights them: they leave.
  def on_timer({:look, player} = name, _data, ctx) do
    living = living(ctx, player)

    cond do
      living == [] -> :ok
      Enum.any?(living, & &1.in_combat?) -> [{:timer, name, @look_ms}]
      true -> for unit <- living, do: {:despawn, unit.guid}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp living(ctx, player) do
    for guid <- Context.spawned(ctx, {:dagun, player}),
        %{alive?: true} = unit <- [Context.creature(ctx, guid)],
        do: unit
  end

  # In front of the turret as it was placed, each looking back at it.
  defp places(%{position: {x, y, z}, spawn_rotation: {yaw, _pitch, _roll}}) do
    for side <- @beside do
      {{x - @ahead * :math.sin(yaw) + side * :math.cos(yaw), y,
        z - @ahead * :math.cos(yaw) - side * :math.sin(yaw)}, yaw + :math.pi()}
    end
  end
end
