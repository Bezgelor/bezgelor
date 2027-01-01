defmodule BezgelorWorld.Handler.BugReportHandler do
  @moduledoc """
  The client's two report windows (docs/design/bug-reports.md, "The client's windows"). A report about
  a player goes to the staff queue (`BezgelorWorld.Social.ReportPlayer`, docs/design/player-reports.md).

    * `BugReportHandler.Window` - ClientReportBug (0x0830), the Report a Bug window of the
      Interface menu: a BugSubcategory id, the picked unit and quest, up to 500 characters of
      text. It becomes a bug report like `/c bug` does (`source: "client_window"`), with the same
      context and rate limit. No message answers it in the client's table, so the player is
      told with a system chat line.
    * `BugReportHandler.Incident` - ClientIncidentReport (0x06C5), the Report Player window
      (/report, the Report buttons on chat lines, mail and invites): spam, bot, cheat or AFK
      about another player. That is moderation, not a bug: it is logged and put on the event
      stream as `player.reported` for staff; the player ignore the client asks for is not added
      yet (GitHub issue filed).
  """

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ClientIncidentReport, ClientReportBug}
  alias BezgelorWorld.BugReport.{Categories, Chat, Reports}
  alias BezgelorWorld.Zone.Instance

  require Logger

  defmodule Window do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state), do: BezgelorWorld.Handler.BugReportHandler.window(payload, state)
  end

  defmodule Incident do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state), do: BezgelorWorld.Handler.BugReportHandler.incident(payload, state)
  end

  @doc false
  def window(payload, state) do
    session = state.session_data

    case ClientReportBug.read(PacketReader.new(payload)) do
      {:ok, packet, _reader} ->
        # Both ids are logged raw: which of the two 32-bit fields is the unit and which the quest
        # is read from the client's layout, not yet seen on the wire.
        Logger.info(
          "[BugReport] client window: subcategory #{packet.subcategory_id}, unit field #{packet.unit_id}, " <>
            "quest field #{packet.quest_id}, #{String.length(packet.description)} characters"
        )

        {unit_id, quest_id} = order_fields(packet.unit_id, packet.quest_id)

        attrs = %{
          source: "client_window",
          area: Categories.area_for_subcategory(packet.subcategory_id),
          subcategory_id: packet.subcategory_id,
          quest_id: nonzero(quest_id),
          target_creature_id: creature_id(session, unit_id),
          description: packet.description
        }

        lines =
          case Reports.file(session, attrs) do
            {:ok, report} ->
              ["Thank you! Your report (number #{report.id}) was sent to the developers.",
               "We will send you a mail when we have looked at it."]

            {:error, reason} ->
              [Chat.refusal(reason)]
          end

        {:reply_multi_world_encrypted, Chat.packets(lines), state}

      {:error, reason} ->
        Logger.warning("[BugReport] Could not parse ClientReportBug: #{inspect(reason)}")
        {:ok, state}
    end
  end

  @doc false
  def incident(payload, state) do
    session = state.session_data

    case ClientIncidentReport.read(PacketReader.new(payload)) do
      {:ok, packet, _reader} ->
        reason = ClientIncidentReport.reason(packet)
        source = ClientIncidentReport.source(packet)

        BezgelorWorld.Social.ReportPlayer.file(session, packet)

        Logger.info(
          "[BugReport] player report: #{reason} (#{source}), target character #{packet.character_id}" <>
            if(packet.permanent_ignore, do: ", ignore requested", else: "")
        )

        Bezgelor.Events.emit(:player_reported, %{
          character_id: session[:character_id],
          account_id: session[:account_id],
          reason: reason,
          source: source,
          target_character_id: if(packet.character_id == 0, do: nil, else: packet.character_id),
          ignore: packet.permanent_ignore
        })

      {:error, reason} ->
        Logger.warning("[BugReport] Could not parse ClientIncidentReport: #{inspect(reason)}")
    end

    {:ok, state}
  end

  # The layout puts the unit first and the quest second (the Lua call's order). If that cannot be
  # right (the "quest" is no Quest2 id but the "unit" is), take them the other way round: the
  # field order has not been seen on the wire.
  defp order_fields(unit, quest) do
    if quest != 0 and not quest?(quest) and quest?(unit), do: {quest, unit}, else: {unit, quest}
  end

  defp quest?(id), do: match?({:ok, _}, BezgelorData.get_quest(id))

  defp nonzero(0), do: nil
  defp nonzero(n), do: n

  # The creature template of the unit the player picked in the window, when it is in the zone.
  defp creature_id(session, guid), do: unit_creature_id(session, guid)

  @doc """
  The creature id of unit `guid` in the player's zone, or nil (no such unit, not a creature, 0).
  Also used for the unit a player picks in the Field Kit's bug wizard.
  """
  @spec unit_creature_id(map(), integer() | nil) :: integer() | nil
  def unit_creature_id(_session, guid) when guid in [0, nil], do: nil

  def unit_creature_id(session, guid) do
    case {session[:world_id], session[:instance_id]} do
      {nil, _} ->
        nil

      {world_id, instance_id} ->
        case Instance.get_entity({world_id, instance_id || 1}, guid) do
          {:ok, %{creature_id: id}} -> id
          _ -> nil
        end
    end
  catch
    :exit, _ -> nil
  end
end
