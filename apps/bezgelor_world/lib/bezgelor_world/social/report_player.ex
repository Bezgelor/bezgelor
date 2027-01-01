defmodule BezgelorWorld.Social.ReportPlayer do
  @moduledoc """
  Files what the client's Report Player window sends (ClientIncidentReport, 0x06C5) in the staff
  queue, `BezgelorDb.PlayerReports` (docs/design/player-reports.md).

  The report holds what a player wrote: neither the text nor a name goes to the server log or to the
  event stream. The reporter is told nothing by the server: the client confirms by itself and has no
  message for a refusal.

  An account files at most `max_per_hour` new reports in an hour, 20 by default (a designed value):
  `config :bezgelor_world, :player_reports, max_per_hour: ..`.
  """

  alias BezgelorDb.{Friendships, PlayerReports}
  alias BezgelorDb.Schema.PlayerReport
  alias BezgelorProtocol.Packets.World.ClientIncidentReport

  require Logger

  @default_max_per_hour 20

  # Character and mail ids are bigint; the message has room for more.
  @ids 1..0x7FFFFFFFFFFFFFFF

  @doc "New reports an account may file in any hour."
  @spec max_per_hour() :: pos_integer()
  def max_per_hour do
    :bezgelor_world
    |> Application.get_env(:player_reports, [])
    |> Keyword.get(:max_per_hour, @default_max_per_hour)
  end

  @doc "File the window's message for the player whose connection session is `session`."
  @spec file(map(), ClientIncidentReport.t()) ::
          {:ok, PlayerReport.t()} | {:error, :no_account | :rate_limited | :invalid}
  def file(session, %ClientIncidentReport{} = packet) do
    account_id = session[:account_id]

    if is_integer(account_id),
      do: session |> attrs(packet) |> PlayerReports.file(max_per_hour()) |> answer(account_id),
      else: {:error, :no_account}
  end

  defp answer({:ok, report, :new}, _account_id) do
    Logger.info("[ReportPlayer] report #{report.id} filed (#{report.reason}, #{report.source})")
    {:ok, report}
  end

  defp answer({:ok, report, :again}, _account_id) do
    Logger.info("[ReportPlayer] report #{report.id} sent again (#{report.reports} times)")
    {:ok, report}
  end

  defp answer({:error, :rate_limited}, account_id) do
    Logger.warning(
      "[ReportPlayer] not filed: account #{account_id} sent #{max_per_hour()} reports in the last hour"
    )

    {:error, :rate_limited}
  end

  # Only the fields: the changeset holds what the player wrote.
  defp answer({:error, %Ecto.Changeset{errors: errors}}, _account_id) do
    Logger.warning("[ReportPlayer] not filed: #{inspect(Keyword.keys(errors))} not valid")
    {:error, :invalid}
  end

  defp attrs(session, packet) do
    target = target(packet)

    %{
      realm_id: BezgelorCore.Realm.id(),
      reporter_account_id: session[:account_id],
      reporter_character_id: session[:character_id],
      reporter_name: session[:character_name],
      target_account_id: target && target.account_id,
      target_character_id: (target && target.id) || id(packet.character_id),
      target_name:
        cut(
          (target && target.name) || ClientIncidentReport.typed_name(packet),
          PlayerReport.max_name()
        ),
      reason: to_string(ClientIncidentReport.reason(packet)),
      source: to_string(ClientIncidentReport.source(packet)),
      text: cut(ClientIncidentReport.text(packet), PlayerReport.max_text()),
      mail_id: id(ClientIncidentReport.mail_id(packet)),
      happened_at: happened_at(packet),
      world_id: session[:world_id],
      zone_id: session[:zone_id]
    }
  end

  # By the identity in the message, or by the name typed into the window.
  defp target(packet) do
    name = ClientIncidentReport.typed_name(packet)

    cond do
      id(packet.character_id) -> Friendships.character(packet.character_id)
      name -> name |> cut(PlayerReport.max_name()) |> Friendships.character_by_name()
      true -> nil
    end
  end

  defp id(id) when id in @ids, do: id
  defp id(_), do: nil

  # Postgres has no text with a zero character in it.
  defp cut(nil, _max), do: nil
  defp cut(text, max), do: text |> String.replace("\0", "") |> String.slice(0, max)

  # A chat line's report says how long ago the line was shown. A client keeps its lines for one
  # session, so anything but the last day is a wrong number.
  defp happened_at(packet) do
    with :chat <- ClientIncidentReport.source(packet),
         days when is_float(days) and days <= 0.0 and days > -1.0 <-
           ClientIncidentReport.days_from_now(packet) do
      DateTime.add(DateTime.utc_now(), round(days * 86_400_000), :millisecond)
    else
      _ -> nil
    end
  end
end
