defmodule BezgelorWorld.Zone.ServiceHooks do
  @moduledoc """
  What the zone instance does for the everyday services, one call per event
  (the instance holds no logic of its own, like `BezgelorWorld.Zone.DuelHooks`):

    * `died/2`: a player died (a creature or the world killed it, not a duel):
      its equipped items lose durability and it is told, in a task so the
      database work stays out of the zone;
    * `dealt_hit/2`, `took_hit/2`: a hit the player landed or took wears its
      weapon or an armor piece (`BezgelorWorld.Durability.Wear`);
    * `recall/2`: a recall cast went off (the Teleport effect of the Recall
      spell): the player is sent to its bind point and the cooldown is saved;
    * `left/2`: the player left the zone (forget its wear counters).

  The wear counters live in `state.services` (per player guid).
  """

  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.{Durability, Recall}
  alias BezgelorWorld.Durability.{Service, Wear}
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance
  alias BezgelorWorld.Zone.Stored

  require Logger

  @doc "The initial `state.services`."
  @spec new() :: map()
  def new, do: %{wear: %{}}

  # -- durability -------------------------------------------------------------------

  @doc "Player `guid` died: its equipment loses durability (not for a duel)."
  @spec died(map(), non_neg_integer()) :: map()
  def died(state, guid) do
    # (The death itself is the stream's combat.death, emitted by Zone.EventHooks.died/3.)
    case state.player_info[guid] do
      %{no_death_loss: true} = info -> put_in(state.player_info[guid], Map.delete(info, :no_death_loss))
      _ -> lose_durability(state, guid)
    end
  end

  defp lose_durability(state, guid) do

    with %{character: %{id: character_id}, connection: connection} <- state.player_info[guid] do
      zone = {state.zone_id, state.instance_id}

      run(fn ->
        case Service.death(character_id) do
          {:ok, %{changes: []}} ->
            :ok

          {:ok, result} ->
            send_packets(
              connection,
              result.packets ++ [Service.death_log(guid, Durability.death_loss())]
            )

            if result.broken_changed?, do: ZoneInstance.refresh_equipment(zone, guid)

          {:error, _} ->
            :ok
        end
      end)
    end

    state
  end

  @doc "A hit player `guid` landed: its weapon wears."
  @spec dealt_hit(map(), non_neg_integer()) :: map()
  def dealt_hit(state, guid), do: hit(state, guid, :dealt)

  @doc "A hit player `guid` took: its armor wears."
  @spec took_hit(map(), non_neg_integer()) :: map()
  def took_hit(state, guid), do: hit(state, guid, :taken)

  defp hit(state, guid, kind) do
    case state.player_info[guid] do
      %{character: %{id: character_id}, connection: connection} ->
        services = Map.get(state, :services) || new()
        wear = Map.get(services.wear, guid, Wear.new())
        {wear, loss} = Wear.hit(wear, kind)
        state = Map.put(state, :services, put_in(services, [:wear, guid], wear))
        if loss, do: wear_task(state, guid, character_id, connection, loss)
        state

      _ ->
        state
    end
  end

  defp wear_task(state, guid, character_id, connection, loss) do
    zone = {state.zone_id, state.instance_id}

    run(fn ->
      case Service.wear(character_id, loss) do
        {:ok, %{changes: []}} ->
          :ok

        {:ok, result} ->
          send_packets(connection, result.packets)
          if result.broken_changed?, do: ZoneInstance.refresh_equipment(zone, guid)

        {:error, _} ->
          :ok
      end
    end)
  end

  @doc "Forget a player's wear counters."
  @spec left(map(), non_neg_integer()) :: map()
  def left(state, guid) do
    case Map.get(state, :services) do
      nil -> state
      services -> Map.put(state, :services, update_in(services, [:wear], &Map.delete(&1, guid)))
    end
  end

  # -- recall -----------------------------------------------------------------------

  @doc """
  The Recall spell's Teleport effect ran for player `guid`: teleport it to its
  bind point (the connection does the map change, like any spell teleport) and
  start the persisted cooldown. Without a usable bind point the player stays
  and is told; `{:error, :unavailable}` when it could not be read (`Zone.Stored`).
  """
  @spec recall(map(), non_neg_integer()) :: :ok | {:error, atom()}
  def recall(state, guid) do
    with %{character: %{id: character_id}, connection: connection} = info <-
           state.player_info[guid] do
      case if(info[:ghost], do: {:error, :dead}, else: destination(character_id)) do
        {:ok, location} ->
          Logger.info(
            "[Recall] character #{character_id} recalls to #{inspect(location.position)}"
          )

          started = DateTime.utc_now()
          Stored.write("recall cooldown", character_id, fn -> Recall.cooldown_started(character_id, started) end)

          :telemetry.execute([:bezgelor, :recall, :cast], %{count: 1}, %{
            character_id: character_id
          })

          send(connection, {:teleport_to, Map.put(location, :source, :recall)})
          :ok

        {:error, reason} = error ->
          Logger.warning("[Recall] character #{character_id}: recall refused (#{reason})")
          send_packets(connection, [ServerChat.system(recall_refusal(reason))])
          error
      end
    else
      _ -> {:error, :not_here}
    end
  end

  defp destination(character_id) do
    with {:ok, destination} <- Stored.read("bind point", character_id, fn -> Recall.destination(character_id) end),
         do: destination
  end

  defp recall_refusal(:dead), do: "You can't recall while dead."
  defp recall_refusal(:unavailable), do: "You cannot recall right now. Try again in a moment."
  defp recall_refusal(_), do: "You have no place to recall to."

  # -- plumbing ---------------------------------------------------------------------

  defp send_packets(connection, packets) do
    for {opcode, payload} <- Service.encode(packets),
        do: Connection.send_packet(connection, opcode, payload)

    :ok
  end

  defp run(fun) do
    Task.start(fn ->
      try do
        fun.()
      rescue
        error -> Logger.warning("[Durability] task failed: #{Exception.message(error)}")
      end
    end)

    :ok
  end
end
