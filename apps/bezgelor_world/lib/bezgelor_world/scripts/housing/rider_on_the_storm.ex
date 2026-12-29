defmodule BezgelorWorld.Scripts.Housing.RiderOnTheStorm do
  @moduledoc """
  Rider on the Storm (challenge 631), the challenge of the Whirlwind (plug 212): "Collect as many
  crystals as possible before time expires", 18 crystals in 1:00. Its units stand on the plot by
  `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`; this module is the funnel's script
  (Malgrave Dustwind, Creature2 37662), `BezgelorWorld.Scripts.Housing.AirInfusedCrystal` the
  crystals' (37718).

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md, a recording): a player who
  walks into the green disc at the funnel's foot is carried up the funnel and drifts in the air
  around and above it, then falls back into the disc and is carried up again; crystals hang in the
  air around the funnel, and touching one counts it, with no key and no cast; the first one touched
  starts the challenge (its tracker shows 1/18 when it first appears). The funnel lifts a player
  whose challenge is on cooldown too.

  The funnel stands where the cell is clear, and lifts as Malgrave's Tanglewind Dust Devil (36581,
  the same visibility prerequisite, 5353) does: a living player within `foot_range/0` m of its foot
  is cast Dust Devil Swoop (`swoop/0`, Spell4 39913), whose ForcedMove row is a kind 11 launch with
  a 40 m arc. The player's own client makes that jump (`BezgelorWorld.Spell.SupportEffects`, as a
  trampoline's), and the spell's GravityMultiplier 0.5 doubles it, to `launch_apex/0` m: above the
  funnel (`funnel_height/0`, its model's 24.3 m by its header bounds at modelScale 2.0), as the
  recording shows the player drifting around and above it. The spell's MoveSpeedMultiplier 2.0 lets
  the player steer to the crystals on the way down. Designed (docs/design/designed-values.md,
  "Housing plug challenges"): the foot's range, and that the Whirlwind casts the spell at all (no
  client table links the funnel to it).

  A crystal counts for a player who touches it and runs the challenge, or can start it (the first
  one starts it); it is then out of that player's sight for `crystal_ms/0`, and other players still
  see and take it. The touch is the crystal's model, which is drawn above its origin
  (PRP_Floating_EldanPowerCrystal_001: 2.71 to 7.09 m up by its header bounds, at modelScale 0.9):
  a sphere of `crystal_range/0` m about the point `crystal_height/0` m above the unit, its
  half-height plus a player's hit radius. A player who flies through it between two position
  updates touches it (`sweep: true`).

  A crystal taken plays, for its taker alone, the visuals of `crystal_visual/0`: the glow and the
  sound (Play_Potent_Loftite_Aura) of the Loftite crystals a player jumps through in Algoroc. No
  client table gives the crystal a spell or a sound; a player who played the game remembers a
  shard's sound like theirs (designed, docs/design/designed-values.md, "Housing plug challenges").

  Logs `[Rider]`.
  """
  use BezgelorWorld.Script, creature: [37_662], range: 3.0, name: "RiderFunnel"

  require Logger

  @challenge 631

  @doc "Challenge 631, Rider on the Storm."
  def challenge, do: @challenge

  @doc "The Air-Infused Crystal's Creature2 id (37718)."
  def crystal, do: 37_718

  @doc "How close to the funnel's foot a player is caught by it (m, three dimensions)."
  def foot_range, do: 3.0

  @doc "Spell4 39913, Dust Devil Swoop: a kind 11 launch, gravity x0.5 and speed x2 for 7 s."
  def swoop, do: 39_913

  @doc "How high the funnel is drawn (m): its model's 24.3 m (header bounds) at modelScale 2.0."
  def funnel_height, do: 48.6

  @doc "How high Dust Devil Swoop throws a player (m): its 40 m arc under GravityMultiplier 0.5."
  def launch_apex, do: 80.0

  @doc "How close a player comes to a crystal's model to take it (m, three dimensions)."
  def crystal_range, do: 3.0

  @doc "How far above its unit a crystal's model is drawn (m): the middle of its header bounds."
  def crystal_height, do: 4.4

  @doc "How long a taken crystal is out of its taker's sight (ms)."
  def crystal_ms, do: 30_000

  @doc """
  Spell4 29931, the Loftite Cliffs jump buff of Algoroc, cast for its visuals alone on a player who
  takes a crystal: Spell4VisualGroup 4484, which 40401 ("Crystal Jump Through") and 42750 share.
  """
  def crystal_visual, do: 29_931

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:auto_attack, :self, false}
     ], %{}}
  end

  @impl true
  def on_enter_range(%{guid: player} = p, _ctx) do
    if Map.get(p, :alive?, true) do
      Logger.debug("[Rider] the Whirlwind launches #{player}")
      [{:apply_aura, player, swoop(), :self}]
    else
      :ok
    end
  end
end

defmodule BezgelorWorld.Scripts.Housing.AirInfusedCrystal do
  @moduledoc """
  An Air-Infused Crystal (Creature2 37718) in the air around the Whirlwind: a player who touches its
  model (`RiderOnTheStorm.crystal_range/0` m about the point `RiderOnTheStorm.crystal_height/0` m
  above the unit, on the way through too) takes it, which counts one for Rider on the Storm
  (the first one starts it); it is then out of that player's sight for
  `RiderOnTheStorm.crystal_ms/0`, and the player sees and hears `RiderOnTheStorm.crystal_visual/0`
  (`BezgelorWorld.Scripts.Housing.RiderOnTheStorm`).
  """
  # (range, range_height: RiderOnTheStorm.crystal_range/0 and crystal_height/0)
  use BezgelorWorld.Script,
    creature: [37_718],
    range: 3.0,
    range_height: 4.4,
    sweep: true,
    name: "AirInfusedCrystal"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.RiderOnTheStorm

  require Logger

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:auto_attack, :self, false}
     ], %{taken: MapSet.new()}}
  end

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    s = Context.state(ctx)
    challenge = RiderOnTheStorm.challenge()

    cond do
      not Map.get(p, :alive?, true) or MapSet.member?(s.taken, player) ->
        :ok

      Context.challenge(ctx, player, challenge) != nil ->
        Logger.debug("[Rider] crystal #{ctx.owner} taken by #{player}")
        {[{:challenge, player, {:advance, 1}, challenge} | out_of_sight(player)], take(s, player)}

      # The first crystal starts the challenge where it may start (its plot, off cooldown) and
      # counts; it goes out of sight only if the challenge now runs.
      true ->
        Logger.debug("[Rider] crystal #{ctx.owner} starts Rider on the Storm for #{player}")

        [
          {:challenge, player, :start, challenge},
          {:challenge, player, {:advance, 1}, challenge},
          {:timer, {:started, player}, 0}
        ]
    end
  end

  @impl true
  def on_timer({:started, player}, _data, ctx) do
    s = Context.state(ctx)

    if Context.challenge(ctx, player, RiderOnTheStorm.challenge()) != nil and
         not MapSet.member?(s.taken, player),
       do: {out_of_sight(player), take(s, player)},
       else: :ok
  end

  def on_timer({:back, player}, _data, ctx) do
    s = Context.state(ctx)
    {[{:show_to, player, :self}], %{s | taken: MapSet.delete(s.taken, player)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp take(s, player), do: %{s | taken: MapSet.put(s.taken, player)}

  defp out_of_sight(player),
    do: [
      {:hide_from, player, :self},
      {:visual, player, RiderOnTheStorm.crystal_visual(), as_target: true},
      {:timer, {:back, player}, RiderOnTheStorm.crystal_ms()}
    ]
end
