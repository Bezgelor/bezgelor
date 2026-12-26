defmodule BezgelorWorld.Scripts.DeathbringerKala do
  @moduledoc """
  The challenge of Deathbringer Kala in "Enemy at the Gates" (6175 Exile, 6373 Dominion; Wilderrun; GitHub #2366).
  Her flag, the Banner of Trials (Creature2 58529), did nothing, so a player who came while she was dead had to wait
  for her respawn.

  From the client's tables: the banner's activate spell is Spell4 68534 "Q6175 & Q6373 Custom Activate" (2 s), offered
  while "Challenge and Defeat Deathbringer Kala" (9618 / 9774) is open (Prerequisite 28184), and Kala (28167) is
  neutral: she starts no fight. The patch notes of 20 June 2014 say of the event: "She can now be attacked at any time
  except right after her defeat. She will despawn after she exits combat, after she is defeated, or in a few minutes if
  she is left alone in the middle of her vignette. Her flag should reset in all cases."

  Designed (docs/design/designed-values.md, "The Banner of Trials calls Deathbringer Kala"): using the banner is the
  challenge. A Kala who stands there takes it up and attacks the player; one who fights already is left as she is; and
  when none is alive, one comes to her place for the fight. That one goes when she leaves combat, or after
  `idle_ms/0` if no fight began. Who stands there from the start stays, and is attacked without the banner as before.

  The banner answers only a player whose own quest is at that step, as the client offers it. The Kala it calls is
  there for the quest: her defeat counts for it as the other's does, and gives no experience and no loot.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @banner 58_529
  @kala 28_167
  # Where she was captured, on the platform by the banner.
  @place {2374.69, -719.6405, -3159.632}
  @yaw 1.069359
  @near 60.0
  @idle_ms 180_000
  # "Challenge and Defeat Deathbringer Kala": 9618 and 9774, as `{quest, objective index}`.
  @steps [{6175, 2}, {6373, 3}]

  @doc "How long a Kala the banner called waits without a fight (ms)."
  def idle_ms, do: @idle_ms

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @banner}, _kind, ctx) do
    if at_the_step?(Context.quest_log(ctx, player)), do: challenge(player, kalas(ctx)), else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp challenge(player, []) do
    [
      {:spawn, @kala, @place, %{tag: :kala, yaw: @yaw, keep_height: true, experience: false}},
      {:set_flags, {:spawned, :kala}, %{no_loot: true}},
      {:engage, {:spawned, :kala}, player},
      {:timer, :idle, @idle_ms}
    ]
  end

  defp challenge(player, kalas),
    do: if(Enum.any?(kalas, & &1.in_combat?), do: :ok, else: [{:engage, hd(kalas).guid, player}])

  defp at_the_step?(%QuestLog{} = log),
    do: Enum.any?(@steps, fn {quest, index} -> QuestLog.objective_active?(log, quest, index) end)

  defp at_the_step?(_log), do: false

  # The one the banner called lost her opponents, or never had one.
  @impl true
  def on_unit_evade(%{guid: guid}, ctx) do
    if guid in Context.spawned(ctx, :kala), do: [{:despawn, guid}], else: :ok
  end

  @impl true
  def on_timer(:idle, _data, ctx) do
    for guid <- Context.spawned(ctx, :kala),
        %{alive?: true, in_combat?: false} <- [Context.creature(ctx, guid)],
        do: {:despawn, guid}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp kalas(ctx),
    do:
      ctx |> Context.creatures_in_range(@place, @near) |> Enum.filter(&(&1.creature_id == @kala))

  defmodule Lines do
    @moduledoc """
    What Deathbringer Kala says: her Creature2ActionText (498) has two lines for the start of a fight and two for her
    defeat; one of each is said (NPCSay).
    """
    use BezgelorWorld.Script, creature: 28_167

    @starts [372_285, 372_286]
    @defeats [372_287, 372_288]

    @impl true
    def on_enter_combat(_target, _ctx), do: [say(@starts)]

    @impl true
    def on_death(_killer, _ctx), do: [say(@defeats)]

    defp say(lines), do: {:say, :self, Enum.map(lines, &{:text_id, &1})}
  end
end
