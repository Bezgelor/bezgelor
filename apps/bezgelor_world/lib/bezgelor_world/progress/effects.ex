defmodule BezgelorWorld.Progress.Effects do
  @moduledoc """
  Carries out the effects `BezgelorWorld.Progress.Engine` returns: database
  writes (`BezgelorWorld.Progress.Store`), packets to the player's
  connection, the zone showing a new title, realm-first announcements, log
  lines and telemetry.

  `ctx` is `%{character_id, name, connection, zone, guid}`; `connection` is
  nil for an offline character (the portal edits one): packets and zone
  updates are skipped, the rest happens.
  """

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerRealmFirstAchievement
  alias BezgelorWorld.Progress.Store
  alias BezgelorWorld.WorldManager
  alias BezgelorWorld.Zone.Instance

  require Logger

  @spec run([tuple()], map()) :: :ok
  def run(effects, ctx) do
    Logger.metadata(character_id: ctx.character_id, character: ctx.name)
    Enum.each(effects, &effect(&1, ctx))
  end

  defp effect({:send, packet}, %{connection: pid}) when is_pid(pid), do: send_packet(pid, packet)
  defp effect({:send, _packet}, _ctx), do: :ok

  defp effect({:save_achievements, rows}, ctx), do: Store.impl().save_achievements(ctx.character_id, rows)
  defp effect({:delete_achievement, id}, ctx), do: Store.impl().delete_achievement(ctx.character_id, id)
  defp effect({:save_titles, rows}, ctx), do: Store.impl().save_titles(ctx.character_id, rows)
  defp effect({:save_active_title, id}, ctx), do: Store.impl().save_active_title(ctx.character_id, id)

  defp effect({:save_reputation, faction, amount}, ctx),
    do: Store.impl().save_reputation(ctx.character_id, faction, amount)

  defp effect({:delete_reputation, faction}, ctx),
    do: Store.impl().delete_reputation(ctx.character_id, faction)

  # Lore and exploration (BezgelorWorld.Lore.Events)
  defp effect({:save_datacube, kind, id, progress}, ctx), do: Store.impl().save_datacube(ctx.character_id, kind, id, progress)
  defp effect({:delete_datacube, kind, id}, ctx), do: Store.impl().delete_datacube(ctx.character_id, kind, id)

  defp effect({:save_archive, article, unlocked, viewed}, ctx),
    do: Store.impl().save_archive(ctx.character_id, article, unlocked, viewed)

  defp effect({:delete_archive, article}, ctx), do: Store.impl().delete_archive(ctx.character_id, article)
  defp effect({:save_hex_groups, zone_map, ids}, ctx), do: Store.impl().save_hex_groups(ctx.character_id, zone_map, ids)
  defp effect({:delete_hex_groups, which}, ctx), do: Store.impl().delete_hex_groups(ctx.character_id, which)
  defp effect({:save_tutorial, id}, ctx), do: Store.impl().save_tutorial(ctx.character_id, id)
  defp effect({:delete_tutorials, which}, ctx), do: Store.impl().delete_tutorials(ctx.character_id, which)

  # The zone moves reputation objectives of quests (Quest.PlayerQuests.reputation_standing/3).
  defp effect({:zone_reputation, faction, amount}, %{zone: zone, guid: guid}) when not is_nil(zone) and is_integer(guid) do
    Instance.reputation_standing(zone, guid, faction, amount)
  catch
    :exit, _ -> :ok
  end

  defp effect({:zone_reputation, _faction, _amount}, _ctx), do: :ok

  # The zone broadcasts the title to everyone who sees the player (ServerTitleSet).
  defp effect({:zone_title, title_id}, %{zone: zone, guid: guid}) when not is_nil(zone) and is_integer(guid) do
    Instance.title_changed(zone, guid, title_id)
  catch
    :exit, _ -> :ok
  end

  defp effect({:zone_title, _title_id}, _ctx), do: :ok

  # The zone completes the path missions that are this zone map (an Explorer's cartography).
  defp effect({:zone_map_complete, map_zone}, %{zone: zone, guid: guid})
       when not is_nil(zone) and is_integer(guid) do
    Instance.map_completed(zone, guid, map_zone)
  catch
    :exit, _ -> :ok
  end

  defp effect({:zone_map_complete, _map_zone}, _ctx), do: :ok

  # Realm First: announce to everyone, once, when nobody completed it before.
  defp effect({:realm_first, achievement_id}, ctx) do
    unless Store.impl().completed_by_others?(ctx.character_id, achievement_id) do
      packet = %ServerRealmFirstAchievement{achievement_id: achievement_id, name: ctx.name}
      payload = encode(packet)

      count =
        for {_account, %{connection_pid: pid}} when is_pid(pid) <- WorldManager.list_sessions(), reduce: 0 do
          n ->
            Connection.send_packet(pid, packet.__struct__.opcode(), payload)
            n + 1
        end

      Logger.info("[Achievement] Realm first: #{ctx.name} completed achievement #{achievement_id}; told #{count} players")
    end

    :ok
  end

  # A "Realm First" goes to whoever completed its achievement first on the realm, and to those who did with them: a
  # group's members complete it one after the other within moments. The tracker then grants it like a scripted one.
  @together_s 60
  defp effect({:realm_first_claim, first_id, achievement_id, at}, ctx) do
    unless Store.impl().completed_before?(achievement_id, DateTime.add(at, -@together_s, :second)),
      do: BezgelorWorld.Progress.publish(ctx.character_id, {:scripted_grant, first_id})

    :ok
  end

  defp effect({:log, level, message}, _ctx), do: Logger.log(level, message)

  defp effect({:tradeskill_reward, achievement_id}, ctx) do
    for packet <- BezgelorWorld.Tradeskills.achievement_reward(ctx.character_id, achievement_id),
        do: effect({:send, packet}, ctx)

    :ok
  end

  # Achievements, titles and reputation changes go on the event stream (which fires the
  # same telemetry events); other engine telemetry (title.set) stays telemetry only.
  @stream_events %{
    [:bezgelor, :achievement, :completed] => :achievement_completed,
    [:bezgelor, :title, :granted] => :title_granted,
    [:bezgelor, :title, :revoked] => :title_revoked,
    [:bezgelor, :reputation, :changed] => :reputation_changed,
    [:bezgelor, :lore, :datacube] => :datacube_found,
    [:bezgelor, :zone, :map_completed] => :zone_map_completed
  }

  defp effect({:telemetry, name, measurements, metadata}, _ctx) do
    case Map.fetch(@stream_events, name) do
      {:ok, event} ->
        attrs = measurements |> Map.delete(:count) |> Map.merge(metadata)
        attrs = if event == :reputation_changed, do: Map.put(attrs, :amount, Map.get(attrs, :delta)), else: attrs
        Bezgelor.Events.emit(event, attrs)

      :error ->
        :telemetry.execute(name, measurements, metadata)
    end
  end

  defp send_packet(pid, %module{} = packet) do
    Logger.debug("[Progress] #{inspect(module)} #{inspect(packet, limit: 8)}")
    Connection.send_packet(pid, module.opcode(), encode(packet))
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
