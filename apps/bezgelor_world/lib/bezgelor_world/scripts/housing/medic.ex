defmodule BezgelorWorld.Scripts.Housing.Medic do
  @moduledoc """
  Medic! (challenge 1073), the challenge of the Medical Station (plug 181): "Treat the wounded
  before they perish", 20 in 1:55. The station's five Invisible Spawn Points (Creature2 56195 to
  56199) stand on its five beds by `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`;
  this module is their script (a bed), `BezgelorWorld.Scripts.Housing.Patient` the patients'.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: four recordings, a player's
  description and the client tables):

    * wounded patients lie on the station's beds whether anybody plays or not, and talk; a bed that
      empties has a new patient a few seconds later (one recording: 1 to 3 s after most
      treatments; another: 3.7 s, once about 29 s);
    * a patient is a Lightly (56192), Seriously (56193) or Critically (56194) Wounded Patient. Its
      activate spell is a client minigame: "Bandaging Wound" and "Stopping the Bleeding" a rapid tap
      (ClientSideInteraction 1024, 1025), "Performing Major Surgery" two presses at the precise times,
      out and back (1026);
    * a treated patient stands up, thanks the player and fades away; the first treatment starts the
      challenge and every treatment counts one, whatever the patient;
    * a patient nobody treats says its dying line and fades away (a critically wounded one about 22 s
      after it came; recorded twice, after the challenge was complete).

  Designed (docs/design/designed-values.md, "Housing plug challenges"):

    * a bed takes its first patient `first_admit_ms/0` after it is spawned, and a new one
      `refill_ms/0` after its patient is gone;
    * a new patient is Lightly, Seriously or Critically Wounded by `kinds/0`'s weights.

  Logs `[Medic]`.
  """
  use BezgelorWorld.Script, creature: [56_195, 56_196, 56_197, 56_198, 56_199], name: "MedicalBed"

  require Logger

  alias BezgelorWorld.Script.Context

  @challenge 1073
  @lightly 56_192
  @seriously 56_193
  @critically 56_194

  # The patients and how often each comes: {Creature2 id, weight}. Guess, after the run whose 20
  # treatments were 10 lightly, 5 seriously and 5 critically wounded patients.
  @kinds [{@lightly, 2}, {@seriously, 1}, {@critically, 1}]

  @doc "Challenge 1073."
  def challenge, do: @challenge

  @doc "The patients' Creature2 ids: Lightly, Seriously and Critically Wounded."
  def patients, do: [@lightly, @seriously, @critically]

  @doc "The patients a bed takes, with their weights."
  def kinds, do: @kinds

  @doc "How long after a bed is spawned it takes its first patient: {min, max} ms."
  def first_admit_ms, do: {500, 3_000}

  @doc """
  How long after its patient is gone a bed takes a new one: {min, max} ms. Guess, after the
  recordings (1 to 3 s after most treatments, the healed patient fading 1 to 5 s after its
  treatment; once 3.7 s after a patient perished).
  """
  def refill_ms, do: {2_000, 6_000}

  @doc "A patient kind picked by `kinds/0`'s weights (`roll` in 0..total-1, or random)."
  @spec pick(non_neg_integer() | nil) :: non_neg_integer()
  def pick(roll \\ nil) do
    total = @kinds |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    roll = roll || :rand.uniform(total) - 1

    Enum.reduce_while(@kinds, roll, fn {kind, weight}, left ->
      if left < weight, do: {:halt, kind}, else: {:cont, left - weight}
    end)
  end

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:timer, :admit, between(first_admit_ms())}
     ], %{patient: nil}}
  end

  @impl true
  def on_unload(_ctx), do: [{:despawn, {:spawned, :patient}}]

  @impl true
  def on_timer(:admit, _data, ctx) do
    s = Context.state(ctx)

    case Context.owner(ctx) do
      %{position: position, rotation: rotation} when s.patient == nil ->
        kind = pick()
        data = Map.merge(Context.spawn_data(ctx) || %{}, %{bed: ctx.owner})

        {[
           {:spawn, kind, position,
            keep_height: true,
            yaw: yaw(rotation),
            stand_state: BezgelorWorld.Scripts.Housing.Patient.pose(kind),
            tag: :patient,
            script_data: data}
         ], %{s | patient: kind}}

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Its patient is gone (treated or perished): a new one later.
  @impl true
  def on_signal(:discharged, _data, ctx) do
    {[{:timer, :admit, between(refill_ms())}], %{Context.state(ctx) | patient: nil}}
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp between({low, high}), do: low + :rand.uniform(high - low + 1) - 1

  defp yaw({yaw, _pitch, _roll}) when is_number(yaw), do: yaw
  defp yaw(_rotation), do: 0.0
end

defmodule BezgelorWorld.Scripts.Housing.Patient do
  @moduledoc """
  A wounded patient of the Medical Station (Creature2 56192 Lightly, 56193 Seriously, 56194
  Critically Wounded Patient), spawned on a bed by `BezgelorWorld.Scripts.Housing.Medic`.

    * it lies on the bed (`pose/1`) with its wound's health (`health_pct/1`), and says a line of its
      kind when it comes and every `moan_ms/0` (the client's lines: `lines/1`);
    * its activate spell's minigame passed (the spell's Activate effect): it is treated. The first
      treatment starts Medic! (1073) for the player and every treatment counts one; it stands up
      at full health, says a thank-you line and is gone `leave_ms/0` later;
    * a minigame failed: it says a line of pain and can be treated again (guess: no recording shows
      a failure);
    * untreated `lifetime_ms/1` after it came: it says its dying line, stands up and is gone
      `perish_ms/0` later.

  Its bed takes a new patient when it is gone.
  """
  use BezgelorWorld.Script, creature: [56_192, 56_193, 56_194], name: "WoundedPatient"

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.Medic

  @lightly 56_192
  @seriously 56_193
  @critically 56_194

  # StandStates: 0 Stand, 1 Sit, 2 LyingDown.
  @stand 0
  @sit 1
  @lying 2

  @doc """
  The patient's pose on its bed: lying down, a Seriously Wounded Patient sitting. Guess, after the
  recordings (patients lying on their backs, a seriously wounded one sitting hunched forward).
  """
  def pose(@seriously), do: @sit
  def pose(_kind), do: @lying

  @doc """
  The patient's health on its bed (percent). A recording's target frame: a Seriously Wounded
  Patient at 7.3k of 24.3k (30%), a Lightly Wounded one about half, a Critically Wounded one a
  sliver.
  """
  def health_pct(@lightly), do: 50
  def health_pct(@seriously), do: 30
  def health_pct(@critically), do: 5
  def health_pct(_kind), do: 50

  @doc """
  How long an untreated patient lives (ms). A Critically Wounded Patient perished 22 s after it came,
  twice in a recording; the others outlived 26 s (Lightly) and 22 s (Seriously) there. The two
  others are a guess, longer for a lighter wound.
  """
  def lifetime_ms(@lightly), do: 40_000
  def lifetime_ms(@seriously), do: 30_000
  def lifetime_ms(_kind), do: 22_000

  @doc "How long a treated patient stands before it is gone (ms; recordings: 1 to 5 s)."
  def leave_ms, do: 2_500

  @doc "How long after its dying line a perished patient is gone (ms; a recording: 1.7 to 2.5 s)."
  def perish_ms, do: 2_000

  @doc "How often an untreated patient says a line of pain: {min, max} ms (guess)."
  def moan_ms, do: {8_000, 14_000}

  @doc """
  The client's lines (LocalizedText) of a patient kind: `:pain` when it comes and while it waits,
  `:dying` when it perishes, `:thanks` when it is treated. The three kinds' banks, as the
  recordings' chat names their speakers.
  """
  def lines(@lightly),
    do: %{
      pain: [530_393, 530_394, 530_395, 530_396, 530_397],
      dying: [530_904],
      thanks: [529_828, 529_829, 529_830, 529_831, 529_832]
    }

  def lines(@seriously),
    do: %{
      pain: [530_411, 530_412, 530_413, 530_414, 530_415],
      dying: [530_901],
      thanks: [529_828, 529_829, 529_830, 529_831, 529_832]
    }

  def lines(_critically),
    do: %{
      pain: [568_602, 568_603, 568_604, 568_605, 568_606],
      dying: [568_601],
      thanks: [
        568_620,
        568_621,
        568_622,
        568_623,
        568_624,
        568_625,
        568_626,
        568_627,
        568_628,
        568_629
      ]
    }

  @impl true
  def on_load(ctx) do
    kind = kind(ctx)

    {[
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
       {:auto_attack, :self, false},
       {:set_health, :self, {:pct, health_pct(kind)}},
       say(kind, :pain),
       {:timer, :moan, between(moan_ms())},
       {:timer, :perish, lifetime_ms(kind)}
     ], %{state: :waiting}}
  end

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    s = Context.state(ctx)
    kind = kind(ctx)

    if s.state == :waiting do
      Logger.debug("[Medic] #{player} treated a patient (#{kind}) on plot #{inspect(plot(ctx))}")

      start =
        if Context.challenge(ctx, player, Medic.challenge()) == nil,
          do: [{:challenge, player, :start, Medic.challenge()}],
          else: []

      {start ++
         [
           {:challenge, player, {:advance, 1}, Medic.challenge()},
           {:cancel_timer, :moan},
           {:cancel_timer, :perish},
           {:set_health, :self, {:pct, 100}},
           {:stand_state, :self, @stand},
           say(kind, :thanks),
           {:timer, :leave, leave_ms()}
         ], %{s | state: :treated}}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_interaction_failed(_player, _unit, _spell4_id, ctx) do
    if Context.state(ctx).state == :waiting, do: [say(kind(ctx), :pain)], else: :ok
  end

  @impl true
  def on_timer(:moan, _data, ctx) do
    if Context.state(ctx).state == :waiting,
      do: [say(kind(ctx), :pain), {:timer, :moan, between(moan_ms())}],
      else: :ok
  end

  def on_timer(:perish, _data, ctx) do
    s = Context.state(ctx)

    if s.state == :waiting do
      {[
         {:cancel_timer, :moan},
         say(kind(ctx), :dying),
         {:set_flags, :self, %{untargetable: true}},
         {:stand_state, :self, @stand},
         {:timer, :leave, perish_ms()}
       ], %{s | state: :perished}}
    else
      :ok
    end
  end

  def on_timer(:leave, _data, ctx) do
    case (Context.spawn_data(ctx) || %{})[:bed] do
      bed when is_integer(bed) ->
        [{:signal, {:creature, bed}, :discharged, nil}, {:despawn, :self}]

      _ ->
        [{:despawn, :self}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp say(kind, bank),
    do: {:say, :self, Enum.map(Map.fetch!(lines(kind), bank), &{:text_id, &1})}

  defp kind(ctx) do
    case Context.owner(ctx) do
      %{creature_id: id} when id in [@lightly, @seriously, @critically] -> id
      _ -> @lightly
    end
  end

  defp between({low, high}), do: low + :rand.uniform(high - low + 1) - 1

  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end
