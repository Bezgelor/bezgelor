defmodule BezgelorWorld.Zone.Translocate do
  @moduledoc """
  The Explorer's path ability "Translocate Beacon" (Spell4Base 38113): "Activation: Saves your current position. Second
  Press: Returns you to your saved position. Greater teleport distances result in longer cooldown times. Cannot be used in
  PvP instances." (text 507225).

  Its spell has one Fluff row: retail's server did the rest. What the client's tables say of it:

    * The spell's own cooldown is an hour. Six spells, "Translocate Cooldown" (69723, 69733, 69735, 69744 to 69746, "time
      increases by distance teleported"), set what is left of it to 0, 30 s, 1 min, 2.5 min, 5 min or 30 min. So the press
      that saves a place sets it to nothing, and the one that returns to the time of its distance (`cooldown_ms/1`; where
      one time ends and the next begins is ours).
    * The unit at the saved place is Creature2 53806.
    * The client refuses the press where it cannot be used (prerequisite 26796: a dungeon, a raid, an adventure, a Warplot, a
      PvP instance, on a mount, in a vehicle). `Spell.Prerequisite` has no rule for all of its conditions, so the server
      asks here (`usable?/2`). Two parts of it are left to the client: no press under a spell of group 479 or 480 (the
      encounters that forbid it), and none in a fight where condition 217 holds, which no source of ours names.

  The place is the player's, in the zone's player info as `:translocate`, and the connection has a copy
  (`{:translocate, place}`) which it gives the next zone (`restored/3`), like the vanity pet's. A logout ends it. The
  connection keeps its copy until the player has left for the place: a teleport it refuses gives the place back
  (`restored/3`).
  The guesses are in docs/design/designed-values.md, "The Translocate Beacon".
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Zone.{Lifts, Platforms, Summons}

  require Logger

  @base 38_113
  # Its tiers' Spell4 rows.
  @tiers [58_701, 58_805, 58_806]
  @unit 53_806

  # The instances where the ability cannot be used at all (`Rules.kind/1`).
  @barred [:dungeon, :raid, :adventure, :warplot, :pvp]

  # ModifySpellCooldown (`Spell.CooldownModifier`): the cooldowns of a Spell4Base, set to a time.
  @of_base 0
  @set 3

  # {up to this far (m), the cooldown (ms)}; farther, and from another map, @longest.
  @cooldowns [{100.0, 30_000}, {250.0, 60_000}, {500.0, 150_000}, {1_000.0, 300_000}]
  @longest 1_800_000

  # The place has no time of its own; a summoned unit must have one.
  @unit_ms 7 * 24 * 3_600_000

  @type place :: %{
          character_id: integer(),
          world_id: non_neg_integer(),
          zone_id: non_neg_integer() | nil,
          position: {float(), float(), float()},
          rotation: {float(), float(), float()}
        }

  @doc "The ability's Spell4Base id."
  @spec base() :: pos_integer()
  def base, do: @base

  @doc "The ability's Spell4 ids, one per tier."
  @spec tiers() :: [pos_integer()]
  def tiers, do: @tiers

  @doc "Does the cast `request` press the ability?"
  @spec press?(map()) :: boolean()
  def press?(%{spell4_base_id: @base}), do: true

  def press?(%{spell4_id: id}) when is_integer(id),
    do: match?({:ok, %{base_spell_id: @base}}, Store.get(:spells, id))

  def press?(_request), do: false

  @doc "The cooldown (ms) of a return over `distance` metres; nil from another map."
  @spec cooldown_ms(number() | nil) :: pos_integer()
  def cooldown_ms(nil), do: @longest

  def cooldown_ms(distance) do
    Enum.find_value(@cooldowns, @longest, fn {far, ms} -> if distance <= far, do: ms end)
  end

  @doc """
  Player `guid` pressed the ability: the place where they stand is saved, or they go back to the one they saved. Returns the
  state and what the zone does then (its state actions).
  """
  @spec press(map(), non_neg_integer()) :: {map(), [tuple()]}
  def press(state, guid) do
    case {state.player_info[guid], state.entities[guid]} do
      {%{character: %{id: _}} = info, %{position: position} = entity} ->
        cond do
          not usable?(state, info) -> no(state, guid, info, "You can't use that here.")
          place = info[:translocate] -> back(state, guid, info, place, position)
          true -> save(state, guid, info, entity)
        end

      _ ->
        {state, []}
    end
  end

  defp usable?(state, info),
    do:
      Rules.kind(state.zone_id) not in @barred and
        not Enum.any?([:mount, :vehicle, :taxi], &info[&1])

  # Nothing was done: the player is told, and the hour the press started is taken back.
  defp no(state, guid, info, text) do
    {:ok, writer} = ServerChat.write(ServerChat.system(text), PacketWriter.new())
    Connection.send_packet(info.connection, ServerChat.opcode(), PacketWriter.to_binary(writer))
    {state, [cooldown(guid, 0)]}
  end

  @doc """
  Player `guid` has a `place` they did not go back to: they saved it before they came into this zone, or the connection
  could not take them there. The ability is ready. A connection that is not the player's any more has nothing to say.
  """
  @spec restored(map(), non_neg_integer(), place(), pid()) :: {map(), [tuple()]}
  def restored(state, guid, place, connection) do
    case state.player_info[guid] do
      %{character: %{id: id}, connection: ^connection} when id == place.character_id ->
        {put_in(state.player_info[guid][:translocate], place),
         if(place.world_id == state.zone_id, do: [unit(guid, place)], else: []) ++
           [cooldown(guid, 0)]}

      _ ->
        {state, []}
    end
  end

  # An instance, a residence's plot or a tutorial may be gone, or be another one, by the time of the return. What moves
  # under the player's feet is somewhere else by then.
  defp save(state, guid, info, entity) do
    if Rules.instanced?(state.zone_id) or carried?(state, guid, info) do
      no(state, guid, info, "You can't save your position here.")
    else
      place = %{
        character_id: info.character.id,
        world_id: state.zone_id,
        zone_id: info[:world_zone_id] || Map.get(info.character, :world_zone_id),
        position: entity.position,
        rotation: entity.rotation || {0.0, 0.0, 0.0}
      }

      Logger.info(
        "[Translocate] character #{place.character_id} saved #{inspect(place.position)} in world #{place.world_id}"
      )

      send(info.connection, {:translocate, place})

      {put_in(state.player_info[guid][:translocate], place),
       [unit(guid, place), cooldown(guid, 0)]}
    end
  end

  defp back(state, guid, info, place, position) do
    distance = if place.world_id == state.zone_id, do: distance(position, place.position)
    ms = cooldown_ms(distance)

    Logger.info(
      "[Translocate] character #{place.character_id} returns to world #{place.world_id}, #{inspect(distance)} m, cooldown #{ms} ms"
    )

    # (the connection forgets its copy when the player is on their way, or gives it back: `restored/3`)
    send(
      info.connection,
      {:teleport_to,
       place |> Map.delete(:character_id) |> Map.merge(%{source: :spell, translocate: place})}
    )

    state = put_in(state.player_info[guid], Map.delete(info, :translocate))

    state =
      for {unit, %{owner: ^guid, creature_id: @unit}} <- Summons.summons(state),
          reduce: state,
          do: (state -> Summons.remove(state, unit))

    {state, [cooldown(guid, ms)]}
  end

  # (`platform_unit`: what the client says it stands on, a lift too)
  defp carried?(state, guid, info) do
    unit =
      case Platforms.standing_on(state, guid) do
        {unit, _} -> unit
        nil -> info[:platform_unit]
      end

    Platforms.moving?(state, unit) or match?(%{moving: %{}}, Lifts.get(state, unit))
  end

  defp cooldown(guid, ms), do: {:modify_cooldown_of, guid, @of_base, @base, @set, ms / 1}

  # The unit is its owner's alone, and stands where they stood (also on a bridge or a ship).
  defp unit(guid, place) do
    {yaw, _, _} = place.rotation

    {:summon_creature, guid,
     %{
       creature_id: @unit,
       source_spell4_id: 0,
       count: 1,
       position: place.position,
       personal: true,
       keep_height: true,
       yaw: yaw,
       angle: 0.0,
       min_distance: 0.0,
       max_distance: 0.0,
       duration_ms: @unit_ms
     }}
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
