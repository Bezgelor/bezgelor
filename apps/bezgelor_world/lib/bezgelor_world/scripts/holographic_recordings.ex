defmodule BezgelorWorld.Scripts.HolographicRecordings do
  @moduledoc """
  The five Holographic Recording Panels (52589) of the Nursery Observation Rooms, "From Genesis to Revelations" (9014,
  QuestObjective 16300: "Activate the Holographic Recording in each of the Nursery's Observation Rooms").

  Each panel plays one of the Eldan's records of the young Drusera. A recording of the live game shows all five
  (https://www.youtube.com/watch?v=pELeR-F4CAE&t=1824 to 32:51, and 36:50), used by a player who does not have the quest:

    * the panel's text comes in the small window at the left, and in the chat as [Datachron] (LocalizedText 499801, 499818,
      499819, 499836 and 499837: HOLORECORD #1, #3, #8, #11 and #16);
    * four records show Drusera (53401) and the Caretaker (53404), "Q9014 Vignette", behind the glass. They are there at
      once; the first line comes 5 s after the use, the next ones 6 s apart, and both are gone 10 s after the last (all to
      half a second, the same in the four). Until then the panel cannot be used;
    * the fifth plays a cinematic (`BezgelorWorld.Cinematic.DruseraRecording`), its error text comes after it.

  Which record a panel has is read off the recording: the panels are its rooms in turn. The figures' places and facings are
  WorldLocation2 41998, 41999 and 42003 to 42007, one or two behind the glass of each panel (41451 to 41454), which no
  table names; who stands on which is the recording's. For #8 there is one, 3 m up: Drusera on the library's ladder.

  The use counts for the quest by the general rule. Logs `[Holorecord]`.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerUnitInUse}
  alias BezgelorWorld.Cinematic.DruseraRecording
  alias BezgelorWorld.Script.Context

  @panel 52_589
  @drusera 53_401
  @caretaker 53_404

  @first_line_ms 5_000
  @line_ms 6_000
  @leave_ms 10_000
  @text_ms 5_000
  # A panel stands on its marker; the nearest one within this is meant.
  @near 5.0
  # Who is this near when a record starts is told that its panel is in use, and later that it is free again.
  @rooms 150.0
  # Their CreationTypeEnum, which the captured units of the kind were sent with.
  @entity_type %{drusera: 10, caretaker: 0}

  # Holorecord => the panel's place, its text, who stands where (WorldLocation2 position and yaw) and who says what.
  @records %{
    1 => %{
      panel: {2614.326, -1259.188, -6645.437},
      text: 499_801,
      drusera: {{2626.77, -1261.62, -6644.71}, 0.884},
      caretaker: {{2622.62, -1261.96, -6650.03}, -2.762},
      lines: [
        {:drusera, 499_552},
        {:caretaker, 499_553},
        {:drusera, 499_556},
        {:caretaker, 499_575}
      ]
    },
    3 => %{
      panel: {2613.129, -1259.135, -6698.509},
      text: 499_818,
      drusera: {{2629.63, -1261.86, -6704.08}, -1.099},
      caretaker: {{2630.14, -1262.03, -6699.02}, 0.0},
      lines: [
        {:caretaker, 499_618},
        {:drusera, 499_619},
        {:caretaker, 499_626},
        {:drusera, 499_630}
      ]
    },
    8 => %{
      panel: {2605.301, -1259.135, -6719.435},
      text: 499_819,
      drusera: {{2626.89, -1258.98, -6724.76}, -0.969},
      caretaker: nil,
      lines: [{:drusera, 499_637}, {:drusera, 499_633}]
    },
    11 => %{
      panel: {2589.659, -1259.135, -6725.299},
      text: 499_836,
      drusera: {{2597.72, -1262.03, -6737.09}, 0.887},
      caretaker: {{2591.05, -1262.03, -6741.89}, -2.546},
      lines: [
        {:caretaker, 499_639},
        {:drusera, 499_641},
        {:caretaker, 499_643},
        {:drusera, 499_646}
      ]
    },
    16 => %{panel: {2525.67, -1248.72, -6843.82}, text: 499_837, cinematic: DruseraRecording}
  }

  @doc "The records: number => its panel, text, figures and lines."
  def records, do: @records

  @doc "The number of the record the panel at `position` plays, or nil."
  @spec record_at({float(), float(), float()}) :: pos_integer() | nil
  def record_at(position) do
    {number, %{panel: at}} =
      Enum.min_by(@records, fn {_n, r} -> Context.distance(r.panel, position) end)

    if Context.distance(at, position) <= @near, do: number
  end

  @doc "How long a record of `lines` lines plays (ms)."
  def length_ms(lines), do: @first_line_ms + (lines - 1) * @line_ms + @leave_ms

  # State: the records that play, number => {the panel's unit, the players told that it is in use}.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  # No longer bound to the world: what plays ends. (A reload that keeps the script lets it play on.)
  @impl true
  def on_unload(ctx) do
    for {number, playing} <- state(ctx) || %{}, action <- over(number, playing), do: action
  end

  @impl true
  def on_activate(player, %{creature_id: @panel} = unit, _kind, ctx) do
    case record_at(unit.position) do
      nil ->
        :ok

      number ->
        # (the panel stays for a player whose quest it counted for: everyone may play it again)
        {actions, playing} = play(number, @records[number], player.guid, unit.guid, ctx)
        {[{:keep_used, player.guid, unit.guid} | actions], playing}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_cinematic_end(guid, DruseraRecording, _ctx), do: [text(guid, @records[16].text)]
  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  @impl true
  def on_timer({:line, number, who, _n}, text_id, _ctx),
    do: [{:say, {:spawned, {:record, number, who}}, {:text_id, text_id}}]

  def on_timer({:over, number}, _data, ctx) do
    {record, playing} = Map.pop(state(ctx), number)
    {over(number, record), playing}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp play(_number, %{cinematic: cinematic}, guid, _unit, ctx),
    do: {[{:cinematic, guid, cinematic}], state(ctx)}

  defp play(number, record, guid, unit, ctx) do
    if is_map_key(state(ctx), number),
      do: {[text(guid, record.text)], state(ctx)},
      else: start(number, record, guid, unit, ctx)
  end

  defp start(number, record, guid, unit, ctx) do
    told =
      for p <- Context.players(ctx),
          Context.distance(p.position, record.panel) <= @rooms,
          do: p.guid

    figures =
      for {who, creature} <- [drusera: @drusera, caretaker: @caretaker],
          {at, yaw} <- [record[who]] do
        {:spawn, creature, at,
         tag: {:record, number, who}, yaw: yaw, keep_height: true, entity_type: @entity_type[who]}
      end

    lines =
      for {{who, text_id}, n} <- Enum.with_index(record.lines),
          do: {:timer, {:line, number, who, n}, @first_line_ms + n * @line_ms, text_id}

    {[{:log, :info, "[Holorecord] #{guid} plays record #{number}"}, text(guid, record.text)] ++
       figures ++
       lines ++
       [
         in_use(told, unit, true),
         {:timer, {:over, number}, length_ms(length(record.lines))}
       ], Map.put(state(ctx), number, {unit, told})}
  end

  defp over(number, {unit, told}) do
    [
      {:despawn, {:spawned, {:record, number, :drusera}}},
      {:despawn, {:spawned, {:record, number, :caretaker}}},
      in_use(told, unit, false)
    ]
  end

  defp text(guid, text_id),
    do: {:packet, guid, ServerStoryPanelCustomShow.new(:default, text_id, duration_ms: @text_ms)}

  # Takes the panel's highlight, icon and prompt away while its record plays.
  defp in_use(told, unit, in_use?),
    do: {:packet, told, %ServerUnitInUse{unit_id: unit, in_use: in_use?}}
end
