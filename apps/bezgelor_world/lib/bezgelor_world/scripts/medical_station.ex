defmodule BezgelorWorld.Scripts.MedicalStation do
  @moduledoc """
  "The Medical Station" (Quest2 4760, Exile, Kriton's Command Post in Galeras): what retail's quest script told the
  player. A wounded patient is treated with the spray of the Medspray Dispenser, a critical one with the Shock Paddles; the
  client itself picks between a patient's treatment and its refusal by the tool the player has
  (`BezgelorWorld.Zone.ClientSideInteractions.activate_spells/2`), and the tools' ten seconds are
  `BezgelorWorld.Quest.TagAuras`. From a recording (https://www.youtube.com/watch?v=gj9uQrmWz50&t=2494s):

    * taking the quest says which tool is for whom;
    * a patient used without the tool it needs is refused, and the panel names the tool (the RavelSignal of the two
      "... Fail" spells, `Refusal`). The tool in hand stays;
    * the tool goes with the step: the paddles left as the fifth patient was treated, 6 s after they came;
    * some of the patients say thanks a second after the treatment (`Treatment`), beside the client's own lines for them
      (GossipSet 1554, 1555).

  docs/design/designed-values.md, "The Medical Station (4760)".
  """
  use BezgelorWorld.Script, quest: 4760

  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerStoryPanelHide}
  alias BezgelorWorld.Quest.QuestLog

  # The spray's and the paddles' ten seconds.
  @tools [26_710, 26_711]
  # "Pick up the Shock Paddles to heal critical patients and use the Medspray Dispenser to heal wounded patients."
  @both_tools 170_666
  @panel_ms 6_000

  @impl true
  def on_quest_state_change(%{guid: player}, _quest, new, _old, _ctx) do
    cond do
      new == QuestLog.state(:accepted) -> panel(player, @both_tools)
      new == QuestLog.state(:achieved) -> Enum.map(@tools, &{:remove_aura, player, &1})
      true -> :ok
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @doc """
  The panel at the top of the screen, for `player` alone. The one before it is closed first, or the client closes the new
  one when the old one's time is up (`BezgelorWorld.Scripts.ObjectPanels`); in the recording each has its full time.
  """
  def panel(player, text) do
    [
      {:packet, player, %ServerStoryPanelHide{}},
      {:packet, player, ServerStoryPanelCustomShow.new(:urgent, text, duration_ms: @panel_ms)}
    ]
  end

  defmodule Refusal do
    @moduledoc "A patient used without the tool it needs (`BezgelorWorld.Scripts.MedicalStation`)."
    use BezgelorWorld.Script, spell: [44_914, 44_916]

    # "You'll need some Medical Spray to heal this patient.", "You'll need to grab the paddles to heal this patient."
    @needs %{44_914 => 170_507, 44_916 => 170_505}

    @impl true
    def on_cast(player, spell, _hit, _ctx),
      do: BezgelorWorld.Scripts.MedicalStation.panel(player, @needs[spell])
  end

  defmodule Treatment do
    @moduledoc "A patient treated (`BezgelorWorld.Scripts.MedicalStation`)."
    use BezgelorWorld.Script, spell: [28_131, 28_132]

    # Six lines of one bank. In the recording a wounded patient says 170798 and a critical one 170795.
    @thanks %{28_131 => [170_798, 170_799, 170_800], 28_132 => [170_794, 170_795, 170_797]}
    # Two of the recording's five treatments.
    @chance 0.4
    @thanks_ms 1_000

    @impl true
    def on_cast(player, spell, [patient | _], _ctx) do
      if :rand.uniform() < @chance,
        do: [{:timer, {:thanks, player, patient}, @thanks_ms, Enum.random(@thanks[spell])}],
        else: :ok
    end

    def on_cast(_player, _spell, _hit, _ctx), do: :ok

    @impl true
    def on_timer({:thanks, _player, patient}, line, _ctx), do: [{:say, patient, {:line, line}}]
  end
end
