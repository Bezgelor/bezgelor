defmodule BezgelorWorld.Scripts.SuspiciousBushes do
  @moduledoc """
  "Flush the Ambush" (quest 6625, the Cursewood of Celestion): a Bonerazer Ambusher (Creature2 30600) hides in every
  Suspicious Bush (31054, which walks about, and 31055). Two things bring him out, as retail recordings show:

    * **A Decloaking Grenade** (Spell4 34684, cast at the bush). He is in the bush as the grenade bursts; 750 ms later the
      spell's own damage (200 % of the target's maximum health) destroys the bush, and he lies there for 4 s, knocked down
      and Vulnerable (Spell4 35045, "Q6625 - Knockdown"), before he fights the thrower. In two of the three fights looked at he
      begins one of his two attacks as soon as he is up (94ILYzZE7o8 at 1:01 and 1:37).
      https://www.youtube.com/watch?v=94ILYzZE7o8&t=37 and https://www.youtube.com/watch?v=keblFY9jfRQ&t=1535
    * **Coming too close** (text 478028). He attacks at once out of the bush, which is gone a second later. He is not
      stunned, and the bush does not count as searched. https://www.youtube.com/watch?v=AbqtGX_d7KQ&t=52,
      https://www.youtube.com/watch?v=keblFY9jfRQ&t=3093 and https://www.youtube.com/watch?v=xfD0It6ROes&t=109

  His death pays as any foe's: loot, money, experience and reputation (94ILYzZE7o8 at 0:46, keblFY9jfRQ at 51:46). The bush
  gives nothing. Every bush of the recordings held one. Nobody needs the quest to be ambushed. The grenade's step is
  counted by the general rules (`BezgelorWorld.Zone.PlayerQuests.spell_succeeded/3`).

  Designed (docs/design/designed-values.md, Designed spawns): how close is too close, when the bush leaves, that an ambusher
  nobody fights is gone after a while, and what becomes of a search whose thrower leaves before the damage.
  """

  alias BezgelorWorld.Script.Context

  @bushes [31_054, 31_055]
  @ambusher 30_600
  # Too close (m), measured from the middle of the bush, whose own radius is 2 m.
  @too_close 3.0
  # How long the bush still stands once he has sprung, and how long a destroyed one lies there (ms).
  @springs_ms 1_000
  @falls_ms 250
  # When a search is given up whose grenade did no damage (ms): it bursts and destroys the bush within 1.5 s from its range of 16 m.
  @dud_ms 3_000
  # When he attacks after the knockdown (ms), which lasts 4 s.
  @up_ms 4_100
  # How often an ambusher is looked at who may have lost his fight (ms).
  @idles_ms 30_000

  @doc "The Suspicious Bushes."
  def bushes, do: @bushes

  @doc "How close to the middle of a bush a player comes to be ambushed (m)."
  def too_close, do: @too_close

  @doc "How long the bush still stands once the ambusher has sprung at somebody (ms)."
  def springs_ms, do: @springs_ms

  defmodule Grenade do
    @moduledoc "The Decloaking Grenade: the bush it hits is searched (`BezgelorWorld.Scripts.SuspiciousBushes`)."
    use BezgelorWorld.Script, spell: 34_684

    @impl true
    def on_cast(player, _spell4_id, targets, _ctx),
      do: for(bush <- targets, do: {:signal, {:creature, bush}, :searched, player})
  end

  defmodule Bush do
    @moduledoc "One Suspicious Bush and who hides in it (`BezgelorWorld.Scripts.SuspiciousBushes`)."
    use BezgelorWorld.Script, creature: [31_054, 31_055], range: 3.0

    @knockdown 35_045
    # His attacks and how far each reaches (Spell4 maximum range, m): Furious Strikes, Slash and Dash.
    @attacks [{54_742, 5.0}, {54_817, 14.0}]

    # `n` counts the ambushers it has held; `by` is who searched it, `:sprung` once he came out by himself, else nil.
    @impl true
    def on_load(_ctx), do: {[], %{n: 0, by: nil}}

    @impl true
    def on_signal(:searched, player, ctx) do
      cond do
        hides?(ctx) ->
          {who, state} = next(ctx, player)

          {[
             # (a creature with a script's flags does not walk about either)
             {:stop, :self},
             {:set_flags, :self, %{no_loot: true, no_experience: true}},
             come_out(state),
             {:set_flags, who, %{passive: true}},
             dud()
           ], state}

        # (another grenade before the first one's damage: that one can still destroy the bush)
        is_integer(state(ctx).by) and alive?(ctx) ->
          [dud()]

        true ->
          :ok
      end
    end

    def on_signal(_name, _data, _ctx), do: :ok

    # The grenade's damage destroyed it.
    @impl true
    def on_death(killer, ctx) do
      case state(ctx) do
        %{by: player} = state when is_integer(player) ->
          who = {:spawned, tag(state)}
          foe = killer || player

          [
            {:clear_flags, who, [:passive]},
            {:apply_aura, who, @knockdown},
            {:engage, who, [foe]},
            {:timer, {:up, tag(state), foe}, BezgelorWorld.Scripts.SuspiciousBushes.up_ms()},
            {:timer, :gone, BezgelorWorld.Scripts.SuspiciousBushes.falls_ms()},
            idles(state)
          ]

        _ ->
          :ok
      end
    end

    @impl true
    def on_enter_range(%{guid: guid} = player, ctx) do
      if hides?(ctx) and player.alive? and not player.arriving? and
           Context.riding(ctx, guid) == nil do
        {who, state} = next(ctx, :sprung)

        {[
           {:stop, :self},
           # (too late for a grenade)
           {:set_flags, :self, %{untargetable: true}},
           come_out(state),
           {:engage, who, [guid]},
           {:timer, :gone, BezgelorWorld.Scripts.SuspiciousBushes.springs_ms()},
           idles(state)
         ], state}
      else
        :ok
      end
    end

    # The bush goes, a destroyed one or not, and comes back as one that hides somebody again.
    @impl true
    def on_timer(:gone, _data, ctx) do
      {[
         {:clear_corpse, :self},
         {:leave, :self},
         {:clear_flags, :self, [:no_loot, :no_experience, :untargetable]}
       ], %{state(ctx) | by: nil}}
    end

    # The bush still stands: the thrower left before the damage. Nobody is stunned, and the bush hides somebody again.
    def on_timer(:dud, _data, ctx) do
      state = state(ctx)

      if is_integer(state.by) and alive?(ctx) do
        out =
          case ambushers(ctx, tag(state)) do
            [%{in_combat?: true, guid: guid}] -> [{:clear_flags, guid, [:passive]}, idles(state)]
            [%{guid: guid}] -> [{:despawn, guid}]
            [] -> []
          end

        {[{:clear_flags, :self, [:no_loot, :no_experience]} | out], %{state | by: nil}}
      else
        :ok
      end
    end

    # The knockdown is over: he attacks whom he fights, if that one is in reach. His next attacks are the general rules'
    # (`BezgelorWorld.Zone.CreatureAbilityRotation`).
    def on_timer({:up, tag, foe}, _data, ctx) do
      with [%{in_combat?: true} = him] <- ambushers(ctx, tag),
           %{alive?: true} = player <- Context.player(ctx, foe),
           away = Context.distance(him.position, player.position),
           [_ | _] = attacks <- for({spell4_id, reach} <- @attacks, away <= reach, do: spell4_id) do
        [{:cast, him.guid, Enum.random(attacks), foe}]
      else
        _ -> :ok
      end
    end

    # He lost whom he fought: he does not stay about.
    def on_timer({:idles, tag}, _data, ctx) do
      case for(
             guid <- Context.spawned(ctx, tag),
             %{alive?: true} = c <- [Context.creature(ctx, guid)],
             do: c
           ) do
        [] ->
          :ok

        [%{in_combat?: true}] ->
          [{:timer, {:idles, tag}, BezgelorWorld.Scripts.SuspiciousBushes.idles_ms()}]

        [%{guid: guid}] ->
          [{:despawn, guid}]
      end
    end

    def on_timer(_name, _data, _ctx), do: :ok

    defp hides?(ctx), do: state(ctx).by == nil and alive?(ctx)
    defp alive?(ctx), do: match?(%{alive?: true}, owner(ctx))

    defp ambushers(ctx, tag),
      do:
        for(
          guid <- Context.spawned(ctx, tag),
          %{alive?: true} = c <- [Context.creature(ctx, guid)],
          do: c
        )

    defp dud, do: {:timer, :dud, BezgelorWorld.Scripts.SuspiciousBushes.dud_ms()}

    defp next(ctx, by) do
      state = %{n: state(ctx).n + 1, by: by}
      {{:spawned, tag(state)}, state}
    end

    defp tag(%{n: n}), do: {:ambusher, n}

    defp come_out(state),
      do:
        {:spawn, BezgelorWorld.Scripts.SuspiciousBushes.ambusher(), :self,
         tag: tag(state), loot: true}

    defp idles(state),
      do: {:timer, {:idles, tag(state)}, BezgelorWorld.Scripts.SuspiciousBushes.idles_ms()}
  end

  @doc "Who hides in them."
  def ambusher, do: @ambusher
  @doc false
  def falls_ms, do: @falls_ms

  @doc "How long after the last throw a search is given up whose grenade did no damage (ms): the thrower has left the zone."
  def dud_ms, do: @dud_ms
  @doc false
  def up_ms, do: @up_ms
  @doc false
  def idles_ms, do: @idles_ms
end
