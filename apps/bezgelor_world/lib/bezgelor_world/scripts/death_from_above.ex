defmodule BezgelorWorld.Scripts.DeathFromAbove do
  @moduledoc """
  Death from Above (Quest2 4984, Exo-Site 14, Algoroc; GitHub #4362): "Detonate the Explosive Charges" (QuestObjective 7095:
  ActivateEntity with no `data` and no TargetGroup) and the rock slide it sets off.

  What the client has: Spell4 27731 "Q4984 - Detonate Explosives" (2 s), whose only effect is a RavelSignal to retail's server
  script. It is the use of the Remote Detonator (Item2 12704), which works beside Mercenary Terek (trigger 2224, the area of
  the step before) and which no table gives the player. So the step was done on coming back to Terek, and nothing was set off.
  Its rock slide is Creature2 19359 "Q4984 - Rock Slide - Flavor Creature", the client's Algoroc avalanche: it falls for as
  long as it stands there (Default_Stand, 3.3 s round and round) and comes to rest as it dies (Default_Death, 3.3 s). No table
  says where: here it comes from the edge of the cliff under the three Weak Spots, some 70 m above the gronyx bombardiers.

  `BezgelorWorld.Quest.Abilities` puts the detonation on the tracker for the step (`@designed_casts`). A cast beside Terek:

    1. does the step, and the rock slide comes down the cliff, for everybody in view;
    2. shakes the player's view (VisualEffect 8394, that of Spell4 28470 "Rockslide - Camera Shake");
    3. 2 s later buries the bombardiers under it that nobody is fighting ("Those gronyx ain't never heard the old Granok
       saying: There's always a bigger rock!"). They are back after their usual time, and nobody is paid for them;
    4. after two rounds the slide comes to rest, and is gone 3.3 s later.

  Farther from Terek nothing goes off, and the player is told where to go.

  One slide at a time: a second player's cast during it does the step and shakes their view.

  Designed (docs/design/designed-values.md, "Quest abilities"); no recording of the scene has been read.
  """
  use BezgelorWorld.Script, spell: 27_731

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.Abilities
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.BossKit

  @quest 4984
  @accepted 1
  # WorldLocation2 14397, beside Mercenary Terek (19351), and how near the player must be: "Take cover near me".
  @cover {4639.9, -1070.2, -4295.0}
  @reach 25.0

  @slide 19_359
  # The cliff's edge under the Weak Spots (they lie at z -4347, y -960; the terrain falls away from z -4336 on).
  @cliff {4506.7, -975.0, -4335.0}
  @shake 8394
  @bombardier 19_321
  # The middle one of the three; the others stand 34 and 36 m from it.
  @under {4500.2, -1047.6, -4295.8}
  @buried 45.0

  @hits_ms 2_000
  @round_ms 3_333
  @rests_ms 2 * @round_ms

  @too_far "Take cover near Mercenary Terek before you detonate the charges."

  @doc "How near Mercenary Terek the charges must be set off (m)."
  def reach, do: @reach

  @impl true
  def on_load(_ctx), do: {[], %{sliding: false}}

  @impl true
  def on_cast(player, spell4_id, _targets, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         %{position: at} <- Context.player(ctx, player),
         {:near, true} <- {:near, Context.distance(at, @cover) <= @reach},
         objective when is_integer(objective) <- Abilities.designed_cast_objective(spell4_id) do
      seen = [{:advance_objective, player, objective, 1}, {:visual_effect, player, @shake}]

      if sliding?(ctx), do: seen, else: {seen ++ slide(), %{sliding: true}}
    else
      {:near, false} -> [{:packet, player, ServerChat.system(@too_far)}]
      _ -> :ok
    end
  end

  @impl true
  def on_timer(:hits, _data, ctx) do
    for %{in_combat?: false} = unit <- Context.living(ctx, @bombardier),
        Context.distance(unit.position, @under) <= @buried,
        do: {:kill, unit.guid}
  end

  def on_timer(:rests, _data, _ctx),
    do: [
      {:clear_flags, {:spawned, :slide}, [:invulnerable]},
      {:kill, {:spawned, :slide}},
      {:timer, :gone, @round_ms}
    ]

  def on_timer(:gone, _data, _ctx), do: {[{:despawn, {:spawned, :slide}}], %{sliding: false}}
  def on_timer(_name, _data, _ctx), do: :ok

  defp sliding?(ctx), do: match?(%{sliding: true}, Context.state(ctx))

  defp slide do
    [
      {:spawn, @slide, @cliff,
       tag: :slide, yaw: BossKit.yaw_toward(@cliff, @under), keep_height: true, credit: false},
      {:set_flags, {:spawned, :slide},
       %{passive: true, invulnerable: true, stationary: true, never_fights: true}},
      {:auto_attack, {:spawned, :slide}, false},
      {:timer, :hits, @hits_ms},
      {:timer, :rests, @rests_ms}
    ]
  end
end
