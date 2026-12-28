defmodule BezgelorWorld.LivePlugWire do
  @moduledoc """
  The live events' plugs as a client is sent them, read from the bytes, and a stand-in for the
  committed rows (`designed_live_event_plugs.json`), so that the tests of who gets what do not depend
  on which sockets ship.
  """
  import Bitwise
  import ExUnit.Callbacks, only: [on_exit: 1]

  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.SafeSpots

  @plug_type 15

  @doc """
  The plug entities in `packets` (`[{opcode, payload}]`), in order: `{:up, guid, {socket, plug, flags}}` for each
  ServerEntityCreate of entity type 15, `{:down, guid}` for a ServerEntityDestroy of an id in `known` or of one that came up
  in the same packets.
  """
  def plugs(packets, known \\ []) do
    {found, _known} =
      Enum.flat_map_reduce(packets, known, fn
        {:server_entity_create, data}, known ->
          case create(data) do
            nil -> {[], known}
            {guid, row} -> {[{:up, guid, row}], [guid | known]}
          end

        {:server_entity_destroy, <<guid::little-32, _::binary>>}, known ->
          {if(guid in known, do: [{:down, guid}], else: []), known}

        _other, known ->
          {[], known}
      end)

    found
  end

  # ServerEntityCreate: unit id 32 bits, entity type 6; a plug then has socket 14, plug world 15, flags 6
  # (bits go from the lowest up).
  defp create(<<head::binary-size(10), _::binary>>) do
    bits = :binary.decode_unsigned(head, :little)

    if (bits >>> 32 &&& 0x3F) == @plug_type,
      do:
        {bits &&& 0xFFFF_FFFF,
         {bits >>> 38 &&& 0x3FFF, bits >>> 52 &&& 0x7FFF, bits >>> 67 &&& 0x3F}}
  end

  @doc """
  `{event id => [row]}` instead of the committed plugs, until the test ends, and `spots` and `after_spots` (a decoded
  `designed_live_event_safe_spots.json` and `designed_live_event_after_spots.json`) instead of the committed lists: none
  unless given.
  """
  def put_rows(events, spots \\ %{}, after_spots \\ %{}) do
    _ = LiveEvents.definitions()
    key = {LiveEvents, :data}
    before = :persistent_term.get(key)

    by_world = Map.new(events, fn {id, rows} -> {id, Enum.group_by(rows, & &1.world_id)} end)

    :persistent_term.put(
      key,
      Map.merge(before, %{
        plugs: by_world,
        safe_spots: SafeSpots.parse(spots),
        after_spots: SafeSpots.parse(after_spots)
      })
    )

    on_exit(fn -> :persistent_term.put(key, before) end)
  end

  @doc "No event on by configuration, calendar or override, and whatever was there back after the test."
  def quiet_events do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    for key <- keys, do: Application.delete_env(:bezgelor_world, key)

    on_exit(fn ->
      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)
  end
end
