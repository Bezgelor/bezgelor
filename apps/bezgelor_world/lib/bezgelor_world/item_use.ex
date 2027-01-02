defmodule BezgelorWorld.ItemUse do
  @moduledoc """
  Using an item up once its ItemSpecial's cast has executed (`Spell.Caster` action
  `{:item_used, use}`; see `BezgelorWorld.Handler.ItemUseHandler`).

  An item that gives something to keep, in whichever step of its spell
  (`Caster.gives_to_keep?/1`), is used up before the first one (`consume_first/2`), and its
  cast ends there when the player no longer has it. The others (food, potions, devices) are
  looked up again by guid and used up as the first execution runs. An item whose cast was
  cancelled or interrupted before it executed (it never gets here) keeps its charge.
  `use` is `%{guid: item guid, character_id: id, zone: {world, instance}, entity_guid: guid}`.
  """

  alias BezgelorDb.{Achievements, Characters, Repo, WriteBehind}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerAchievementUpdate
  alias BezgelorWorld.{Inventory, Progress}
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @doc "Use the item up (a charge or one of the stack) and tell the client."
  @spec consume(map(), pid()) :: :ok
  def consume(%{guid: guid, character_id: character_id} = use, connection) do
    with {:ok, model, item_id} <- use_item(character_id, guid),
         {:ok, packets} <- Inventory.commit(model) do
      # "You consumed a ..." (Achievement type 80)
      BezgelorWorld.Progress.publish(character_id, {:item_consumed, item_id})
      notify(use, connection, packets)
    else
      other ->
        Logger.debug("[ItemUse] #{guid} not used up: #{inspect(other)}")
        :ok
    end
  rescue
    error ->
      Logger.warning("[ItemUse] using item #{inspect(guid)} up failed: #{Exception.message(error)}")
      :ok
  end

  @doc """
  Use the item up before its cast executes, and tell the client. `{:error, :no_item}` when the
  player no longer has it: the cast does not execute then.
  """
  @spec consume_first(map(), pid()) :: :ok | {:error, term()}
  def consume_first(use, connection) do
    with {:ok, receipt} <- consume_with(use, fn -> :ok end) do
      tell_used(use, connection, receipt)
    end
  end

  # The item is used up by now: a fault while telling of it must not keep the effect back (or stop
  # the zone, whose process this is).
  defp tell_used(%{character_id: character_id, item_id: item_id} = use, connection, receipt) do
    Progress.publish(character_id, {:item_consumed, item_id})
    publish(use, connection, receipt)
    :ok
  rescue
    error ->
      Logger.error("[ItemUse] item #{item_id} used up, telling of it failed: #{Exception.message(error)}")
      :ok
  end

  @doc "Save the item use, its effect and any one-time completion together, without publishing."
  @spec consume_with(map(), (-> :ok | {:error, term()})) ::
          {:ok, {[struct()], [{integer(), integer()}], map() | nil}} | {:error, term()}
  def consume_with(%{guid: guid, character_id: character_id} = use, save_effect) do
    # All queued writes first: what `save_effect` flushes was waited for before the transaction took its locks.
    WriteBehind.transaction(character_id, fn ->
      with :ok <- Characters.lock_for_write(character_id),
           :ok <- check_completion(character_id, use[:completion_gate]),
           {:ok, model} <- use_locked_item(character_id, guid),
           {:ok, packets} <- Inventory.commit(model, emit: false, flush_pending: false),
           :ok <- save_effect.(),
           {:ok, completion} <- save_completion(character_id, use[:completion_gate]) do
        {packets, Inventory.item_deltas(model), completion}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  rescue
    error -> {:error, error}
  catch
    :exit, reason -> {:error, reason}
  end

  @doc "Notify the player and quest system after a combined use has committed."
  def publish(use, connection, {packets, deltas, completion}) do
    BezgelorWorld.EconomyEvents.items(use.character_id, deltas, :consume_charge)

    packets =
      if completion do
        Progress.publish(use.character_id, {:item_use_completed, completion})
        packets ++ [%ServerAchievementUpdate{achievements: [completion]}]
      else
        packets
      end

    notify(use, connection, packets)
  end

  defp check_completion(_character_id, nil), do: :ok

  defp check_completion(character_id, %{ids: ids}) do
    if Achievements.completed_any?(character_id, ids), do: {:error, :already_completed}, else: :ok
  end

  defp save_completion(_character_id, nil), do: {:ok, nil}

  defp save_completion(character_id, %{id: id}) do
    entry = %{
      achievement_id: id,
      data0: 1,
      data1: 0,
      date_completed: DateTime.utc_now() |> DateTime.truncate(:second)
    }

    with :ok <- Achievements.save_all(character_id, [entry]), do: {:ok, entry}
  end

  # The item id comes back too: a use publishes it ("You consumed a ...") once committed.
  defp use_item(character_id, guid) do
    model = Inventory.load(character_id)

    case Inventory.get_item_by_guid(model, guid) do
      nil -> {:error, :no_item}
      item -> with {:ok, model} <- Inventory.use_item(model, item), do: {:ok, model, item.item_id}
    end
  end

  # A competing stack edit must not make this cast write the same quantity
  # another operation already wrote. Price the use from the locked row.
  defp use_locked_item(character_id, guid) do
    case DbInventory.get_item_for_update(character_id, guid) do
      nil -> {:error, :no_item}
      row -> spend(Inventory.new(character_id, [row]), guid)
    end
  end

  defp spend(model, guid) do
    case Inventory.get_item_by_guid(model, guid) do
      nil -> {:error, :no_item}
      item -> Inventory.use_item(model, item)
    end
  end

  defp notify(use, connection, packets) do
    for packet <- packets do
      {:ok, writer} = packet.__struct__.write(packet, PacketWriter.new())
      Connection.send_packet(connection, packet.__struct__.opcode(), PacketWriter.to_binary(writer))
    end

    # CollectItem quest objectives count what is in the bags.
    with {world_id, instance_id} <- use[:zone],
         do: ZoneInstance.items_changed({world_id, instance_id}, use[:entity_guid], :all)

    :ok
  end
end
