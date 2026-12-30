defmodule BezgelorWorld.Zone.PartyScale do
  @moduledoc """
  The creatures of a map whose level is its players' own (`BezgelorWorld.Instances.Rules.party_levels/1`:
  the expeditions of the housing plots) by how many players are in it.

  The health and the damage of such a creature are those of its level times
  `BezgelorWorld.Housing.Expeditions.health_scale/1` and `damage_scale/1`. A creature put into the world
  takes the scale of the players there (`put/2`), and when a player comes or goes the ones already there
  follow, in a fight or not, with the share of their health they had (`players_changed/2`). So a run that
  loses a player does not stay at the strength of the larger group, and one that gains a player does not
  stay easy.

  A map of a fixed level is not touched.
  """

  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.{ServerEntityHealthUpdate, ServerEntityPropertiesUpdate}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{CreatureProperties, CreatureViewers}
  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Zone.Creatures

  require Logger

  # BaseHealth, and the damage-dealt multipliers (physical, tech, magic: `Spell.DamageCalculator`).
  @property_base_health 7
  @damage_dealt_properties [141, 142, 143]

  @doc "The level of the run this zone is, or nil on a map whose level is not its players'."
  @spec run_level(map()) :: pos_integer() | nil
  def run_level(state), do: get_in(state, [:zone_data, :instance, :level])

  @doc "The creature `guid`, just put into the world, takes the scale of the players there."
  @spec put(map(), non_neg_integer()) :: map()
  def put(state, guid) do
    if run_level(state), do: rescale(state, guid, map_size(state.player_info)), else: state
  end

  @doc "There are `players` players in the zone now: its creatures follow."
  @spec players_changed(map(), non_neg_integer()) :: map()
  def players_changed(state, players) do
    # An empty run keeps its strength: it waits for the ones who left it.
    if players > 0 and run_level(state) do
      Logger.info(
        "[PartyScale] #{state.zone_id}/#{state.instance_id}: #{players} players, health x#{Expeditions.health_scale(players)}"
      )

      Enum.reduce(Map.keys(state.zone_creatures.creatures), state, &rescale(&2, &1, players))
    else
      state
    end
  end

  defp rescale(state, guid, players) do
    case state.zone_creatures.creatures[guid] do
      %{entity: %{creature_id: id, level: level, max_health: max, health: health}} = c
      when is_integer(max) and max > 0 ->
        from = Map.get(c, :party_scale, 1.0)
        to = Expeditions.health_scale(players)

        if from == to do
          state
        else
          new_max = max(round(max * to / from), 1)
          new_health = if health > 0, do: max(round(health * to / from), 1), else: 0
          if health > 0, do: tell(guid, new_max, new_health)

          base = CreatureProperties.properties(id || 0, level || 1)
          damage = Expeditions.damage_scale(players) / Expeditions.damage_scale(players_of(from))
          own = Map.get(c.entity, :properties) || %{}
          dealt = Map.new(@damage_dealt_properties, &{&1, (own[&1] || base[&1] || 1.0) * damage})

          update(state, guid, fn c ->
            entity = %{c.entity | max_health: new_max, health: new_health}

            Map.merge(c, %{
              entity: Map.put(entity, :properties, Map.merge(own, dealt)),
              party_scale: to
            })
          end)
        end

      _ ->
        state
    end
  end

  # How many players a health scale is for.
  defp players_of(scale), do: Enum.find(1..5, 1, &(Expeditions.health_scale(&1) == scale))

  defp update(state, guid, fun),
    do: %{state | zone_creatures: Creatures.update(state.zone_creatures, guid, fun)}

  defp tell(guid, max, health) do
    case CreatureViewers.viewers(guid) do
      [] ->
        :ok

      viewers ->
        for packet <- [
              %ServerEntityPropertiesUpdate{
                unit_id: guid,
                properties: [{@property_base_health, max / 1, max / 1}]
              },
              %ServerEntityHealthUpdate{unit_id: guid, health: health}
            ] do
          {:ok, writer} = packet.__struct__.write(packet, PacketWriter.new())
          data = PacketWriter.to_binary(writer)
          Enum.each(viewers, &Connection.send_packet(&1, packet.__struct__.opcode(), data))
        end

        :ok
    end
  end
end
