defmodule BezgelorWorld.Scripts.BugZapper do
  @moduledoc """
  What the five stations of the Electric Defense Perimeter tell the player who recalibrates them ("Bug Zapper", Quest2 6891,
  Mistymurk Camp in Ellevar; GitHub #2474). They count in the order of the operation manual only, 4, 2, 5, 1, 3
  (`BezgelorWorld.Zone.PlayerQuests.activated/5`, which keeps how far the player is); this script says how a use went, as
  recordings of the live game show it
  ([beta](https://www.youtube.com/watch?v=tTN_nFIfMVQ), [2014](https://www.youtube.com/watch?v=RPwvgG37U-o),
  [2016](https://www.youtube.com/watch?v=dLfSKeKixrU&t=1062); docs/design/designed-values.md, "Units used in a set order"):

    * **in its turn**: the player runs faster for 5 s (Spell4 54569, "Q6891 - Adrenaline Rush 1.75x"), and 2.2 s after the
      use a window (Center) says "EDP Station 4 has been successfully calibrated.", for 5 s;
    * **out of turn**, the first station of all included: the station strikes the player (36374, "E.D.P. Attack (Player) -
      Q6891"), who is thrown back and loses a quarter of their health, and 2.2 s later a window warns them, for 8 s. The
      order starts again;
    * **the last one**: neither. The step is done.

  A player who is not on the step (the manual not yet found, the step done) hears nothing. The manual itself is a record of
  `BezgelorWorld.ObjectPanels`.
  """
  use BezgelorWorld.Script, creature: [32_572, 32_744, 32_745, 32_746, 32_747]

  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerStoryPanelHide}
  alias BezgelorWorld.Script.Context

  @quest 6891
  @accepted 1
  @step 12_587

  @rush 54_569
  @shock 36_374

  # "$(rvl_me.name) has been successfully calibrated.", where rvl_me is the station, and "The Electric Defense Perimeter
  # must be recalibrated in the correct sequence outlined in the Operation Manual. Warning: ...".
  @calibrated 302_850
  @station_token "rvl_me"
  @warning 293_984

  # From the end of the use to the window, and how long each window stays.
  @window_after_ms 2_200
  @calibrated_ms 5_000
  @warning_ms 8_000

  @impl true
  def on_activate(%{guid: player}, station, :activate, ctx) do
    cond do
      not on_step?(ctx, player) ->
        :ok

      Context.used_in_order(ctx, player, @step) > 0 ->
        [{:apply_aura, player, @rush}, window(player, calibrated(station))]

      true ->
        [{:cast, :self, @shock, player, keep_rotation: true}, window(player, warning())]
    end
  end

  def on_activate(_player, _station, _kind, _ctx), do: :ok

  # (The window before it is closed first, or its time would close this one.)
  @impl true
  def on_timer({:window, player}, panel, _ctx),
    do: [{:packet, player, %ServerStoryPanelHide{}}, {:packet, player, panel}]

  def on_timer(_name, _data, _ctx), do: :ok

  # The manual is found and the stations are not done: the use of the last one has done the step by now.
  defp on_step?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and
      match?([found, 0 | _] when found > 0, Context.quest_objectives(ctx, player, @quest))
  end

  defp window(player, panel), do: {:timer, {:window, player}, @window_after_ms, panel}

  defp calibrated(station) do
    actor = ServerStoryPanelCustomShow.unit_actor(station, @station_token)

    ServerStoryPanelCustomShow.new(:center, @calibrated,
      duration_ms: @calibrated_ms,
      actors: [actor]
    )
  end

  defp warning, do: ServerStoryPanelCustomShow.new(:center, @warning, duration_ms: @warning_ms)
end
