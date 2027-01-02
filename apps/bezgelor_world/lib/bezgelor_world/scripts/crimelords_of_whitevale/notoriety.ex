defmodule BezgelorWorld.Scripts.CrimelordsOfWhitevale.Notoriety do
  @moduledoc """
  The Blood Scions' notoriety and the loyalty of the three allied gangs, in the client's own window for this adventure
  (the AdventureWhitevale add-on: a bar of 0 to 100 and three marks for each gang, fed by the LuaEvents `WhitevaleAdvShow`
  and `WhitevaleAdvResource`). The client's texts say what moves it: "your progress towards becoming the baddest gang in
  Thermock" (391165), the bonus the Sons of Ravok and the Geargrinders give (391482, 391492), and "You lose notoriety whenever
  you die, get tazed by police officers, or respond slowly to enemies attacking the Null Point" (624270).

  How much each of them is worth is the `notoriety` block of the adventure's data, and ours (docs/design/designed-values.md,
  "Crimelords of Whitevale"). The medals do not read it. The adventure's flow is `Scripts.CrimelordsOfWhitevale`; this script
  only listens to it.
  """
  use BezgelorWorld.Script, map: 1323

  alias BezgelorData.Instances
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow, as: StoryPanel

  # The add-on's bar ends at 100 and it has three marks for a gang: a fourth is an error in its window.
  @full 100
  @marks 3

  defp adventure, do: (Instances.for_world(1323) || %{})["adventure"] || %{}

  # -- the score, as pure functions ---------------------------------------------------------------------------

  @doc "A fresh score: nothing earned, no event won, the Null Point not attacked."
  def new, do: %{score: 0, won: [], attacked: false, over: false}

  @doc "The score after the group won `event_id` (an event that gives nothing leaves it as it is)."
  def won(s, adv, event_id) do
    category = get_in(adv, ["events", to_string(event_id), "category"])
    # The bonus of a gang is for the events after the alliance, and no event gives both.
    gain = Map.get(adv["notoriety"]["gains"], category, 0) + bonus(s, adv, category)
    %{s | score: min(s.score + gain, @full), won: Enum.uniq([event_id | s.won])}
  end

  defp bonus(s, adv, category) do
    Enum.find_value(adv["notoriety"]["bonuses"], 0, fn {gang, b} ->
      if b["category"] == category and loyalty(s, adv, gang) > 0, do: b["points"]
    end)
  end

  @doc "The score after a loss of `points`; it does not go below nothing."
  def lost(s, points), do: %{s | score: max(s.score - points, 0)}

  @doc "How many of a gang's events the group won, as marks of the window."
  def loyalty(s, adv, gang), do: min(Enum.count(adv["alliances"][gang], &(&1 in s.won)), @marks)

  @doc "What the client's window is told: notoriety, the Sons of Ravok, the Rocktown Rollers, the Geargrinders."
  def window(s, adv), do: [s.score | Enum.map(~w(ravok rollers geargrinders), &loyalty(s, adv, &1))]

  # -- the script -----------------------------------------------------------------------------------------------

  @impl true
  def on_load(_ctx), do: {[], new()}

  @impl true
  def on_add_to_map(%{type: :player} = player, ctx), do: [{:lua_event, [player.guid], lua("show"), [true]}, tell(state(ctx), [player.guid])]
  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_public_event_finish(event_id, result, ctx) do
    adv = adventure()
    s = state(ctx)

    cond do
      event_id == adv["main_event"] -> {[{:cancel_timer, :slow}], %{s | over: true}}
      s.over -> :ok
      true -> event_over(event_id, result, s, adv)
    end
  end

  defp event_over(event_id, result, s, adv) do
    stop = if event_id == adv["defend_event"], do: [{:cancel_timer, :slow}], else: []
    after_it = if result == :success, do: won(s, adv, event_id), else: s
    {told(s, after_it, adv) ++ stop, after_it}
  end

  # The attack on the Null Point began: who takes too long pays for it, again and again until it is over. An objective says
  # that it is active at every step of its progress too: only the first one starts the time.
  @impl true
  def on_public_event_objective(event_id, objective_id, :active, _count, ctx) do
    adv = adventure()
    slow = adv["notoriety"]["slow_defence"]
    s = state(ctx)

    if event_id == adv["defend_event"] and objective_id == slow["from_objective"] and not (s.attacked or s.over),
      do: {[{:timer, :slow, slow["after_ms"]}], %{s | attacked: true}},
      else: :ok
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_timer(:slow, _data, ctx) do
    slow = adventure()["notoriety"]["slow_defence"]
    {actions, s} = lose(state(ctx), slow["points"])
    {actions ++ [{:timer, :slow, slow["every_ms"]}], s}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The client's panel says that the medal suffers. That is so for a death (it costs the gold medal) and not for a slow
  # defence, which only the window shows.
  @impl true
  def on_unit_death(%{type: :player}, _killer, ctx) do
    s = state(ctx)

    if s.over do
      :ok
    else
      {actions, after_it} = lose(s, adventure()["notoriety"]["death"])
      {if(actions == [], do: [], else: [loss_panel() | actions]), after_it}
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp lose(s, points) do
    after_it = lost(s, points)
    {told(s, after_it, adventure()), after_it}
  end

  # The window is told only what changed.
  defp told(before, now, adv), do: if(window(before, adv) == window(now, adv), do: [], else: [tell(now, :players)])

  defp tell(s, who), do: {:lua_event, who, lua("resource"), window(s, adventure())}

  defp lua(name), do: adventure()["notoriety"]["lua"][name]

  defp loss_panel do
    panel = adventure()["notoriety"]["loss_panel"]
    {:packet, :players, StoryPanel.new(:informational, panel["text_id"], duration_ms: panel["ms"])}
  end
end
