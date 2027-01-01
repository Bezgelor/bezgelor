defmodule BezgelorWorld.Scripts.EvacuateTempestRefuge do
  @moduledoc """
  "Evacuate Tempest Refuge" (Quest2 5207, Galeras; GitHub #1475): a citizen the player shouts at answers and runs for
  the Chronicle House. The quest's spell, Spell4 28755 "Shout Evacuation Orders", only sends a RavelSignal to retail's
  server script, which we do not have; `BezgelorWorld.Quest.ZoneAbilities` puts it on the tracker and the zone hands this
  script the citizen the shout is for. Without the script the citizen was gone at once.

  What the client tables give (derived):

    * where they go: the quest text sends them to the town's Chronicle House. WorldLocation2 15573 is the row after the
      objective's own marker (15572), stands at the entrance of that house (WorldZone 1121 "Tempest Chronicle House",
      radius 7.26 m) and is named by no client table, as a place only the server's script knew;
    * what they say: LocalizedText 180533 to 180536, four lines in a row ("The Chronicle House, you say?" the last)
      that no client table names either;
    * the citizens in the house afterwards (Creature2 21051 and 21052, "Q5207 (Comp)", shown once the quest is achieved)
      stand there from `designed_scenery.json`.

  Ours (docs/design/designed-values.md, "Evacuate Tempest Refuge"): which line, the beat before the run, its pace, the
  straight way over the ground, and that the runner goes from view after 5 s, before the houses on the way matter.

  The runner is a copy of the citizen for the player alone; the citizen itself is used up for that player, as by any
  quest ability, and stays for everybody else.
  """
  use BezgelorWorld.Script, spell: 28_755

  alias BezgelorWorld.Script.Context

  @lines [180_533, 180_534, 180_535, 180_536]
  # WorldLocation2 15573, at the height of the floor there.
  @chronicle_house {5196.8, -885.7, -2335.8}
  @answer_ms 300
  @run_ms 1_500
  @gone_ms 6_500
  @run_speed 6.0

  @doc "What a citizen may answer (LocalizedText)."
  def lines, do: @lines

  @doc "Where the citizens run to."
  def chronicle_house, do: @chronicle_house

  @impl true
  def on_cast(player, _spell4_id, [unit], ctx) when is_integer(unit) do
    case Context.creature(ctx, unit) do
      %{position: at, rotation: {yaw, _, _}} = citizen ->
        tag = {:evacuated, player, unit}

        look =
          for key <- [:display_info, :outfit_info], id = citizen[key], do: {key, id}

        [
          {:spawn, citizen.creature_id, at,
           [tag: tag, only_for: player, yaw: yaw, faction: citizen.faction] ++ look},
          # (untargetable: the next shout is not for the runner)
          {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true, untargetable: true}},
          {:use_unit, player, unit},
          {:spent, player, unit},
          {:timer, {:answer, tag}, @answer_ms, tag},
          {:timer, {:run, tag}, @run_ms, tag},
          {:timer, {:gone, tag}, @gone_ms, tag}
        ]

      nil ->
        :ok
    end
  end

  def on_cast(_player, _spell4_id, _targets, _ctx), do: :ok

  @impl true
  def on_timer({:answer, _}, tag, _ctx),
    do: [{:say, {:spawned, tag}, {:text_id, Enum.random(@lines)}}]

  def on_timer({:run, _}, tag, _ctx),
    do: [
      {:patrol, {:spawned, tag}, [@chronicle_house],
       speed: @run_speed, mode: :one_shot, ground: true}
    ]

  def on_timer({:gone, _}, tag, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok
end
