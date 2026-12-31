defmodule BezgelorProtocol.PositionSave do
  @moduledoc """
  The periodic position save: while a character moves in the open world, its place is written
  every 5 s (`@interval_ms`), so a crash or kill of the server puts the player back near where
  it was, not where it logged in.

  * One write by id (`BezgelorDb.Characters.save_position/2`), no read first, queued in
    write-behind under the `:position` key: a newer queued position replaces an older one, so a
    character has at most one such write waiting.
  * `unsafe?/2` says when the connection's copy of the place must not be written: a place that
    login would not resume from (on a platform, lift, mount or taxi, in a teleport's hold, inside
    an instance, while dead) is not saved; the next safe save writes the
    place, and logout asks `Zone.FallDamage.place/3` which one to store.
  * The switch: `config :bezgelor_protocol, :periodic_position_save, false` turns it off.

  Ordering with the other writers of the place: a teleport and the instance paths flush the
  character's write-behind queue before they write their own place, and logout queues its place
  behind what is waiting, so a queued periodic write (older) lands first and their write (newer)
  is the last one.
  """

  alias BezgelorDb.{Characters, WriteBehind}

  require Logger

  @interval_ms 5_000
  @skipped_key {__MODULE__, :skipped}

  @doc "Minimum time between two periodic saves of one character, in milliseconds."
  @spec interval_ms() :: pos_integer()
  def interval_ms, do: @interval_ms

  @doc "Is the periodic save switched on? (Default on.)"
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:bezgelor_protocol, :periodic_position_save, true) == true

  @doc """
  Is a save due at monotonic time `now` (milliseconds)? A session that has never saved is due at
  once. The monotonic clock is negative, so the time of the last save is compared as it is and
  never replaced by 0.
  """
  @spec due?(map(), integer()) :: boolean()
  def due?(session, now) do
    case session[:last_position_save] do
      nil -> true
      last when is_integer(last) -> now - last >= @interval_ms
    end
  end

  @doc """
  Must the place not be saved now? True while a taxi, a carried flight, a teleport hold or a
  pending teleport is on, when the player stands on a platform or lift, rides a unit, is in an
  instance, or is dead (controls a ghost).
  """
  @spec unsafe?(map(), integer()) :: boolean()
  def unsafe?(session, now) do
    not is_nil(session[:taxi_flight]) or
      not is_nil(session[:carry_flight]) or
      held?(session[:relocating], now) or
      not is_nil(session[:pending_teleport]) or
      not is_nil(session[:platform]) or
      not is_nil(session[:riding]) or
      (session[:instance_id] || 1) != 1 or
      not is_nil(session[:instance_portal]) or
      (not is_nil(session[:control_guid]) and session[:control_guid] != session[:entity_guid])
  end

  # A rider let off in the air (`BezgelorProtocol.TaxiFlight`, `let_off`) counts as falling this long: a fall of
  # 27 m takes 2 to 3 s. The jump of "High Level Infiltration" (5108), with a rocket pack, takes 12 s and outlasts it.
  @fall_ms 5_000

  @doc """
  The session of a player whose ride has just let them off in the air at `from`, over `to` on the ground: until
  they are down their place is `to` (`place/3`), which is queued for `character_id` at once. It is a place of the
  session's world: it says nothing about a player who has been taken to another one meanwhile.
  """
  @spec let_off(map(), tuple(), tuple(), integer()) :: map()
  def let_off(session, from, to, now) do
    session =
      Map.merge(session, %{
        let_off: %{from: from, to: to, until: now + @fall_ms, world_id: session[:world_id]},
        last_position_save: now
      })

    id = session[:character_id]
    entity = session[:entity]

    if is_integer(id) and enabled?() and is_map(entity) and (session[:instance_id] || 1) == 1 do
      queue(id, %{entity | position: to}, session[:zone_id])
      # (newer than the last place they stood, where they got on: see the connection's logout)
      Map.put(session, :position_saved_at, now)
    else
      session
    end
  end

  @doc """
  Is a player of `session` at `position` still in the air after `let_off/4`: in the same world, and within the time a
  fall takes, or where they were let off (a client that has sent no step since)?
  """
  @spec falling?(map(), tuple(), integer()) :: boolean()
  def falling?(%{let_off: %{from: from, until: until, world_id: world_id}} = session, position, now),
    do: session[:world_id] == world_id and (now < until or position == from)

  def falling?(_session, _position, _now), do: false

  @doc "`entity` where it is to be stored: on the ground under it while it is `falling?/3`."
  @spec place(map(), map(), integer()) :: map()
  def place(session, entity, now) do
    if falling?(session, entity.position, now),
      do: %{entity | position: session.let_off.to},
      else: entity
  end

  defp held?(until, now) when is_integer(until), do: until > now
  defp held?(_, _), do: false

  @retry_ms 1_000

  @doc "After a save skipped in mid-air, the next try, in milliseconds."
  @spec retry_ms() :: pos_integer()
  def retry_ms, do: @retry_ms

  @doc """
  Queue the write of `entity`'s place for `character_id`: location, rotation and, when given,
  the world zone the place is in (`zone_id`, the session's WorldZone id: a walk across a zone line
  changes it without a teleport). The world is written by the teleport and by the logout.
  """
  @spec queue(integer(), map(), integer() | nil) :: :ok
  def queue(character_id, entity, zone_id \\ nil)

  def queue(character_id, %{position: {x, y, z}} = entity, zone_id)
      when is_number(x) and is_number(y) and is_number(z) do
    # A rotation that is not a triple (a facing on a unit) saves as no turn, as the logout does.
    {rx, ry, rz} =
      case entity.rotation do
        {rx, ry, rz} = rotation when is_number(rx) and is_number(ry) and is_number(rz) -> rotation
        _ -> {0.0, 0.0, 0.0}
      end

    attrs =
      %{
        location_x: x,
        location_y: y,
        location_z: z,
        rotation_x: rx,
        rotation_y: ry,
        rotation_z: rz
      }
      |> then(fn attrs ->
        if is_integer(zone_id), do: Map.put(attrs, :world_zone_id, zone_id), else: attrs
      end)

    WriteBehind.enqueue(
      character_id,
      :character,
      fn -> Characters.save_position(character_id, attrs) end,
      key: :position,
      what: "position"
    )
  end

  # A place that is not a coordinate triple is not written, and the connection carries on: a
  # `{:face_unit, guid}` in the position slot (journal of 1.2.0, 2026-12-09) crashed it with a
  # MatchError. Logged once per connection process, the one that queues its saves.
  def queue(character_id, entity, _zone_id) do
    unless Process.get(@skipped_key) do
      Process.put(@skipped_key, true)

      Logger.debug(
        "[PositionSave] character #{character_id}: place #{inspect(Map.get(entity, :position))} " <>
          "is not a coordinate, not saved"
      )
    end

    :ok
  end
end
