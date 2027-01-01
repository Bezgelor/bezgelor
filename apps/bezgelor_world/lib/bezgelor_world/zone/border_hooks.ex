defmodule BezgelorWorld.Zone.BorderHooks do
  @moduledoc """
  A player who leaves a starting zone on foot is told so, and is taken back after `wait_ms/0` unless they turn back
  (GitHub #1676; `BezgelorWorld.ZoneBorder` has the rule, docs/design/designed-values.md the values).

  It looks only when the player enters another WorldZone (`zone_entered/3`), and once more as the wait ends
  (`due/3`): nothing runs on a tick, and a world that is no starting zone costs one map lookup. The wait is `:border` in
  the player's info, a token that the timer's message must carry, so a wait that was given up does nothing.

  Nobody is moved while they fight, are dead, or ride a taxi or a vehicle: it looks again every `again_ms/0`. The place is
  the Holo-Crypt that `/c stuck` takes them to, the nearest of the starting zone.
  """

  alias BezgelorWorld.{Stuck, ZoneBorder}
  alias BezgelorWorld.Zone.CommandHooks

  require Logger

  @wait_ms 30_000
  @again_ms 5_000

  @doc "How long a player has to turn back (ms)."
  @spec wait_ms() :: pos_integer()
  def wait_ms, do: Keyword.get(config(), :wait_ms, @wait_ms)

  @doc "After how long it looks again at a player who cannot be moved now (ms)."
  @spec again_ms() :: pos_integer()
  def again_ms, do: Keyword.get(config(), :again_ms, @again_ms)

  defp config, do: Application.get_env(:bezgelor_world, :zone_border, [])

  @doc "The player `guid` entered WorldZone `world_zone_id`: start the wait, or end it."
  @spec zone_entered(map(), non_neg_integer(), non_neg_integer()) :: map()
  def zone_entered(state, guid, world_zone_id) do
    case {ZoneBorder.home(state.zone_id), state.player_info[guid], state.entities[guid]} do
      {home, %{} = info, %{position: position}} when is_integer(home) ->
        outside? = ZoneBorder.outside?(state.zone_id, world_zone_id, position)

        case {outside?, info} do
          {true, %{border: _}} -> state
          {true, _} -> warn(state, guid, home)
          {false, %{border: _}} -> forget(state, guid)
          {false, _} -> state
        end

      _ ->
        state
    end
  end

  @doc "The wait `token` of the player ran out: take them back if they are still outside."
  @spec due(map(), non_neg_integer(), reference()) :: map()
  def due(state, guid, token) do
    case {state.player_info[guid], state.entities[guid]} do
      {%{border: ^token} = info, %{} = entity} ->
        cond do
          not ZoneBorder.outside?(state.zone_id, zone_of(info, entity), entity.position) ->
            forget(state, guid)

          busy?(state, guid, info) ->
            wait(state, guid, again_ms())

          true ->
            state |> forget(guid) |> take_back(guid, info, entity)
        end

      _ ->
        state
    end
  end

  defp zone_of(info, entity), do: info[:world_zone_id] || entity.zone_id

  defp busy?(state, guid, info) do
    MapSet.member?(state.players_in_combat, guid) or
      Enum.any?([:ghost, :taxi, :vehicle], &(Map.get(info, &1) != nil))
  end

  defp warn(state, guid, home) do
    CommandHooks.say(
      state,
      guid,
      "You are leaving #{name(home)}, and nothing lies beyond. Turn back, or you will be taken back in " <>
        "#{div(wait_ms(), 1_000)} seconds."
    )

    wait(state, guid, wait_ms())
  end

  defp wait(state, guid, ms) do
    token = make_ref()
    Process.send_after(self(), {:border_due, guid, token}, ms)
    put_in(state.player_info[guid][:border], token)
  end

  defp forget(state, guid), do: update_in(state.player_info[guid], &Map.delete(&1, :border))

  defp take_back(state, guid, info, entity) do
    home = ZoneBorder.home(state.zone_id)

    {:ok, location, _kind, label} =
      Stuck.destination(%{
        world_id: state.zone_id,
        position: entity.position,
        faction_id: Map.get(info.character, :faction_id),
        bind: nil,
        # (the Holo-Crypts of the starting zone, not of the ground the player stands on)
        player_zone: home
      })

    Logger.info(
      "[ZoneBorder] player #{guid} left starting zone #{home} (world #{state.zone_id}) at " <>
        "#{inspect(entity.position)}: taken back to #{inspect(location.position)}"
    )

    send(info.connection, {:teleport_to, location})
    CommandHooks.say(state, guid, "You have been taken back to #{label}.")
    state
  end

  defp name(zone_id) do
    with {:ok, %{name_text_id: text_id}} <- BezgelorData.Store.get(:zones, zone_id),
         {:ok, name} when name != "" <- BezgelorData.get_text(text_id) do
      name
    else
      _ -> "this zone"
    end
  end
end
