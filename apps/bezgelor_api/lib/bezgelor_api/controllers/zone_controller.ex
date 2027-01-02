defmodule BezgelorApi.Controllers.ZoneController do
  @moduledoc """
  Controller for zone endpoints.
  """

  import Plug.Conn

  alias BezgelorWorld.Telemetry.Store
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @doc """
  GET /api/v1/zones

  Returns list of active zone instances, each with its tick numbers from the
  metrics store: `tick_p95_ms`, `lateness_p95_ms`, `lateness_max_ms` (how late
  its ticks start), `queue_len` (`nil` before its first tick).
  """
  def index(conn) do
    ticks = tick_stats()

    instances =
      for {zone_id, instance_id, pid} <- InstanceSupervisor.list_instances(),
          info = zone_info(pid) do
        %{
          zone_id: zone_id,
          instance_id: instance_id,
          zone_name: info.zone_name,
          player_count: info.player_count,
          creature_count: info.creature_count,
          total_entities: info.total_entities
        }
        |> Map.merge(tick_fields(ticks, zone_id, instance_id))
      end

    json(conn, 200, %{zones: instances, count: length(instances)})
  end

  @doc """
  GET /api/v1/zones/:id

  Returns details for a specific zone (all instances).
  """
  def show(conn, id) do
    zone_id = parse_id(id)

    case zone_id do
      nil ->
        json(conn, 400, %{error: "Invalid zone ID"})

      zone_id ->
        zone_data = get_zone_data(zone_id)
        instances = get_zone_instances(zone_id)

        if zone_data || length(instances) > 0 do
          response = %{
            zone_id: zone_id,
            zone_name: zone_data[:name] || "Unknown",
            instances: instances,
            instance_count: length(instances),
            total_players: Enum.sum(Enum.map(instances, & &1.player_count))
          }

          json(conn, 200, response)
        else
          json(conn, 404, %{error: "Zone not found"})
        end
    end
  end

  defp get_zone_data(zone_id) do
    case BezgelorData.get_zone(zone_id) do
      {:ok, zone} -> zone
      :error -> nil
    end
  rescue
    _ -> nil
  end

  defp get_zone_instances(zone_id) do
    ticks = tick_stats()

    for {instance_id, pid} <- InstanceSupervisor.list_instances_for_zone(zone_id),
        info = zone_info(pid) do
      %{
        instance_id: instance_id,
        player_count: info.player_count,
        creature_count: info.creature_count,
        total_entities: info.total_entities
      }
      |> Map.merge(tick_fields(ticks, zone_id, instance_id))
    end
  end

  # `nil` for a zone that ended after it was listed: the list goes without it. One that is there and does not answer
  # still fails the request.
  defp zone_info(pid) do
    Instance.info(pid)
  catch
    :exit, reason ->
      if Process.alive?(pid), do: :erlang.raise(:exit, reason, __STACKTRACE__), else: nil
  end

  # Tick numbers from the metrics store (ETS; no call into the zone): the tick
  # p95 (execution time), how late the ticks start (their wait in the zone's
  # mailbox) and the zone's message queue at its last tick.
  defp tick_stats, do: Map.new(Store.zone_stats(), &{{&1.zone_id, &1.instance_id}, &1})

  defp tick_fields(ticks, zone_id, instance_id) do
    case Map.get(ticks, {zone_id, instance_id}) do
      nil ->
        %{tick_p95_ms: nil, lateness_p95_ms: nil, lateness_max_ms: nil, queue_len: nil}

      z ->
        %{
          tick_p95_ms: z.p95_ms,
          lateness_p95_ms: z.lateness_p95_ms,
          lateness_max_ms: z.lateness_max_ms,
          queue_len: z.queue_len
        }
    end
  end

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp parse_id(id) when is_integer(id), do: id

  defp json(conn, status, data) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(data))
  end
end
