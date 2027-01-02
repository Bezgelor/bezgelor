defmodule BezgelorWorld.Spell.CastMethod do
  @moduledoc """
  Spell4Base castMethod and when a cast's effects run.

  The values are the client's `Spell.CodeEnumCastMethod`, registered in order
  by WildStar64.exe 0x1405e8230: Normal 0, Channeled 1, PressHold 2,
  ChanneledField 3, (UNUSED04) 4, ClientSideInteraction 5, RapidTap 6,
  ChargeRelease 7, Multiphase 8, Transactional 9, Aura 10. The tables agree:
  Relentless Strikes and Psychic Frenzy (RapidTap, "instant multi-tap"),
  Charged Shot (ChargeRelease), Quick Draw and Pulse Blast (Multiphase, phases
  in SpellPhase), Electrocute (Channeled).

  A cast's schedule (`schedule/2`) lists its executions (each sends a
  ServerSpellGo and runs the effects):

    * Normal and the others: one, after the cast time (and the earliest
      effect delay), as before.
    * Channeled / ChanneledField: one per pulse, at channelInitialDelay +
      k * channelPulseTime, for (channelMaxTime - channelInitialDelay +
      channelPulseTime) / channelPulseTime pulses: the client's own count (it
      waits for that many ServerSpellGo before showing the cooldown,
      0x14053d1f0 / 0x14053e5a0). Electrocute: 6 pulses, 500 ms apart.
    * Multiphase: one per SpellPhase row, each phaseDelay after the previous
      (Quick Draw 0, 366, 566, 766, 1000 ms, which sums to its cast time), with
      the phase index in ServerSpellGo; an effect runs in the phases its
      phaseFlags bits select (0xFFFFFFFF: every phase, so Shred's single
      damage row hits three times, as its tooltip says; a row that
      strikes its primary target once per cast runs in the first phase only,
      `runs_in_phase?/3`: Whiplash's two slashes).

  Channels and multiphase casts end with ServerSpellFinish (the client's
  0x14053e1b0 finishes the cast and shows a channel's cooldown). When it may
  wait for a channel's auras: `finish_waits_for_auras?/1`.

  Channel columns belong to channels only. When the client loads its spells
  (WildStar64.exe 0x14055e1a4) it builds a spell's channel data (initial
  delay, max time, pulse time, channel flags: 0x14055f661) only for a Spell4
  whose Spell4Base castMethod is Channeled or ChanneledField (the test at
  0x14055eb0a); a spell without channel data has a cast bar of its cast time
  and expects one execution (0x14053d1f0). So the 3,562 Spell4 rows of other
  methods that carry channel columns (2,276 Normal, 957 Multiphase, 295 Aura,
  ...) never channel: Gruh'ar's Fatal Shot 63677 (Normal, 3 s, channel
  1/6/1 s) is a 3 s cast, Octog's Shred 41850 (Multiphase, 2.5 s) its three
  phases (#293). `duration/1` is that cast bar.
  """

  alias BezgelorData.Store

  @normal 0
  @channeled 1
  @press_hold 2
  @channeled_field 3
  @rapid_tap 6
  @charge_release 7
  @multiphase 8

  # Spell4 propertyFlags 0x200: the client's Spell:IsMovingInterrupted, the tooltip's
  # "Stationary" label. That function (0x1405ee7b0) tests bit 0x40 of a runtime word the
  # client builds from the Spell4 row (0x1405688f6-0x140568cf3), and runtime 0x40 is the
  # table's bit 9 (`shr 9; shl 6`, 0x1405689b2). The table's own 0x40 becomes runtime 0x20,
  # which the cast queue reads (0x1403afc0c). Discharge, Electrocute, Flak Cannon and
  # Quantum Cascade have 0x40 and not 0x200: Mobile, they pulse while the caster runs.
  @moving_interrupted 0x200

  # Spell4 propertyFlags 0x10 and 0x1: the spell may be cast while another cast runs. The client's
  # cast check (0x1403afb10) refuses a press with SpellAlreadyCasting while the caster's current
  # cast has time left, and skips that refusal when the running spell has runtime 0x20 (the
  # table's 0x40) or the pressed one has runtime 0x8 or 0x4 (`test byte [info+0x108], 0x20;
  # test cl, 8; test cl, 4` at 0x1403afc0c-0x1403afc27). The remap at 0x1405688f6 builds runtime
  # 0x8 from the table's 0x10 (`shr 4; shl 3`) and runtime 0x4 from its 0x1 (`shl 2`). Atomize,
  # Power Link, Stim Drone and Reap have 0x10; Crush, Shockwave, Urgency and Gate have 0x1.
  @cast_while_casting 0x11

  def normal, do: @normal
  def channeled, do: @channeled
  def press_hold, do: @press_hold
  def rapid_tap, do: @rapid_tap
  def charge_release, do: @charge_release
  def multiphase, do: @multiphase

  @doc "The spell's castMethod (Spell4Base), 0 when unknown."
  @spec of(map()) :: non_neg_integer()
  def of(%{base_spell_id: base}) when is_integer(base) do
    case Store.get_spell4_base(base) do
      {:ok, entry} -> Map.get(entry, :castMethod, 0) || 0
      :error -> 0
    end
  end

  def of(_spell4), do: @normal

  @doc """
  Do further presses of the spell while it is cast belong to the spell itself?
  RapidTap (the next tap), ChargeRelease (a second press of its key, or the
  zone's repeat of the held key) and PressHold. A press of any other spell while it is still cast is
  refused (`BezgelorWorld.Spell.Caster`, SpellAlreadyCasting).
  """
  @spec repress_belongs_to_cast?(map()) :: boolean()
  def repress_belongs_to_cast?(spell4), do: of(spell4) in [@rapid_tap, @charge_release, @press_hold]

  # TelegraphDamage telegraphDamageFlags of a drawing that does not end when its channel's time is up: 0x1000000 is
  # never filled and 0x2000000 never blinks out (0x14054b1b0). displayFlags 0xC: drawn during a cast.
  @telegraph_stays 0x3000000
  @telegraph_drawn 0xC

  @doc """
  May the ServerSpellFinish of this channel wait for the auras it left, with nothing of the channel left on screen?

  Only a ChanneledField's. The client makes a cast the caster's own (unit +0x1600: cast bar, animation, "already casting")
  by 0x1407a1820, which never does for method 3, and does for a Channeled one with a cast bar or pressed by the player;
  that one is let go by its Finish alone (0x14053e1b0 -> 0x1404698a0). A field's visuals go at its last ServerSpellGo
  (0x140541130), and a telegraph with no end time when the channel's time is up, except for the flags above: such a
  field's Finish still comes at its last pulse.
  """
  @spec finish_waits_for_auras?(map()) :: boolean()
  def finish_waits_for_auras?(spell4),
    do: of(spell4) == @channeled_field and not Enum.any?(Store.get_spell4_telegraphs(spell4.id), &telegraph_stays?/1)

  defp telegraph_stays?(row) do
    (Map.get(row, :telegraphTimeEndMs, 0) || 0) == 0 and
      Bitwise.band(Map.get(row, :displayFlags, 0) || 0, @telegraph_drawn) != 0 and
      Bitwise.band(Map.get(row, :telegraphDamageFlags, 0) || 0, @telegraph_stays) != 0
  end

  @ends_with_channel 0x20

  @doc """
  Does this row of a ChanneledField end with the field, whatever time it has left (Spell4Effects flags 0x20)?

  Of the crowd control such fields put on, only Restraint's roots have the flag. On WildStar Logs the 27 that were still
  on at the field's end were off 3,991 to 4,083 ms after the cast, most of them put on anew at 3 s for 3 s. Read from those (inferred: the bit is not
  traced in the client).
  """
  @spec ends_with_channel?(map()) :: boolean()
  def ends_with_channel?(row), do: Bitwise.band(Map.get(row, :flags) || 0, @ends_with_channel) != 0

  @doc "Is it a ChanneledField that pulses more than once?"
  @spec pulsing_field?(map()) :: boolean()
  def pulsing_field?(spell4), do: of(spell4) == @channeled_field and pulse_count(spell4) > 1

  @pulse_grace_ms 40

  @doc "How much longer than its row a state is kept that ends as its field's next pulse comes (`lasts_to_pulse/3`)."
  def pulse_grace_ms, do: @pulse_grace_ms

  @doc """
  `ms`, the time of a crowd control the pulse `index` of the field `spell4` puts on, with a little more when it would run
  out in the very moment of a later pulse (Restraint's 3 s, Tether Mine's 1 s): the pulse comes a few ms late, and the
  zone's sweep in between would free the unit and take the icon away.
  """
  @spec lasts_to_pulse(integer(), map(), non_neg_integer()) :: integer()
  def lasts_to_pulse(ms, spell4, index) do
    pulse = Map.get(spell4, :channel_pulse_time, 0) || 0

    if pulsing_field?(spell4) and ms > 0 and rem(ms, pulse) == 0 and index + div(ms, pulse) < pulse_count(spell4),
      do: ms + @pulse_grace_ms,
      else: ms
  end

  @doc "Is the cast interrupted when the caster moves (propertyFlags 0x200, the \"Stationary\" label)?"
  @spec moving_interrupted?(map()) :: boolean()
  def moving_interrupted?(%{id: id}) do
    flags = Map.get(Store.get_spell4_casting(id), :propertyFlags, 0) || 0
    Bitwise.band(flags, @moving_interrupted) != 0
  end

  @doc """
  May the spell be cast while another cast of the caster runs (propertyFlags 0x10 or 0x1)? The
  client lets such a press through whatever the caster is casting.
  """
  @spec cast_while_casting?(map()) :: boolean()
  def cast_while_casting?(%{id: id}) do
    flags = Map.get(Store.get_spell4_casting(id), :propertyFlags, 0) || 0
    Bitwise.band(flags, @cast_while_casting) != 0
  end

  def cast_while_casting?(_spell4), do: false

  @typedoc """
  `kind` :single, :channel or :multiphase; `steps` the executions in order:
  `at` ms after the cast started, `phase` the ServerSpellGo phase (-1 when
  not multiphase).
  """
  @type schedule :: %{kind: :single | :channel | :multiphase, steps: [%{at: integer(), phase: integer()}]}

  @doc """
  When `spell4`'s executions happen. `single_delay` is the delay of a single
  execution (cast time plus effect delay).
  """
  @spec schedule(map(), non_neg_integer()) :: schedule()
  def schedule(spell4, single_delay) do
    method = of(spell4)
    phases = if method == @multiphase, do: Store.get_spell_phases(spell4.id), else: []

    cond do
      method in [@channeled, @channeled_field] and pulse_count(spell4) > 0 ->
        initial = Map.get(spell4, :channel_initial_delay, 0) || 0
        pulse = spell4.channel_pulse_time

        %{
          kind: :channel,
          steps: for(k <- 0..(pulse_count(spell4) - 1), do: %{at: initial + k * pulse, phase: -1})
        }

      phases != [] ->
        {steps, _} =
          Enum.map_reduce(phases, 0, fn row, at ->
            at = at + (Map.get(row, :phaseDelay, 0) || 0)
            {%{at: at, phase: Map.get(row, :orderIndex, 0) || 0}, at}
          end)

        %{kind: :multiphase, steps: steps}

      true ->
        %{kind: :single, steps: [%{at: single_delay, phase: -1}]}
    end
  end

  @doc """
  How long a creature stands still for its cast of `spell4` (`Zone.ScriptHooks`,
  `Zone.CreatureAbilityRotation`, `casting_until`): its NpcExecutionDelay
  (`npc_execution_delay/1`) when longer than the cast bar; else its cast bar (`duration/1`), except
  for a Multiphase spell without a cast time, which runs its phases while the
  creature goes on fighting (0). Those phases are often a whole sequence
  (Renhakul's Activate Machines 200 s, Kraggar's Tectonic Fracture targeting
  24 s, Sulak's Call of the Mutated 2 s); holding the boss for them stalled
  the encounters. Designed: whether the client lets such a caster act during
  the phases is not settled.
  """
  @spec stand_ms(map()) :: non_neg_integer()
  def stand_ms(spell4) do
    bar =
      if of(spell4) == @multiphase and (Map.get(spell4, :cast_time, 0) || 0) == 0,
        do: 0,
        else: duration(spell4)

    max(bar, npc_execution_delay(spell4))
  end

  @npc_execution_delay 0x23

  @doc """
  The longest NpcExecutionDelay (Spell4Effects type 35) of `spell4`, 0 without one: how
  long, from the start of its cast, the creature casting it waits before it acts again
  (`stand_ms/1`).

  Designed: the client only names the type (3,288 rows in 3,230 creature spells, 3,264 of
  them aimed at the caster). Read as the AI's pause, it is the span of the creature's own
  spell where the tables say so: King Plush's Blocking (a 1 s cast of a 15 s block, its
  last proxy at 15 s) waits 15.5 s, Metal Maw's Reckless Bombardment (a 9 s cast) 19.5 s,
  Mechathorn's Deploy Field Generator (a 1 s cast) 2 s. Read as a delay of the execution
  instead, the block's effects would come after the block. A creature's cast is not
  delayed by it: the execution keeps its own timing.
  """
  @spec npc_execution_delay(map()) :: non_neg_integer()
  def npc_execution_delay(%{id: id}) when is_integer(id) do
    id
    |> Store.get_spell4_effects()
    |> Enum.filter(&(Map.get(&1, :effectType) == @npc_execution_delay))
    |> Enum.map(&(Map.get(&1, :durationTime) || 0))
    |> Enum.max(fn -> 0 end)
  end

  def npc_execution_delay(_spell4), do: 0

  @doc """
  How long the client's cast bar of `spell4` runs (0x14053d1f0): a channel's
  channelMaxTime; a Multiphase spell without a cast time, the sum of its phase
  delays; any other spell its cast time. The channel columns of a spell that
  is not a channel are not read (see the moduledoc).
  """
  @spec duration(map()) :: non_neg_integer()
  def duration(spell4) do
    method = of(spell4)
    cast_time = Map.get(spell4, :cast_time, 0) || 0

    cond do
      method in [@channeled, @channeled_field] and pulse_count(spell4) > 0 ->
        Map.get(spell4, :channel_max_time, 0) || 0

      method == @multiphase and cast_time == 0 ->
        spell4 |> Map.get(:id) |> Store.get_spell_phases() |> Enum.map(&(Map.get(&1, :phaseDelay, 0) || 0)) |> Enum.sum()

      true ->
        cast_time
    end
  end

  @doc """
  How long a cast keeps the player from pressing the same spell again: its `duration/1`, but only the
  cast time of a ChanneledField with a cooldown of its own. Tower Defender's towers (45452, 45459, 45460)
  stand for 21 s with a cooldown of 7.5 s, and a retail recording shows two Flame Towers burning at once.
  """
  @spec press_held_ms(map()) :: non_neg_integer()
  def press_held_ms(spell4) do
    if of(spell4) == @channeled_field and (Map.get(spell4, :cooldown, 0) || 0) > 0,
      do: Map.get(spell4, :cast_time, 0) || 0,
      else: duration(spell4)
  end

  # The client's pulse count (0x14053d1f0): (max - initial + pulse) / pulse.
  defp pulse_count(spell4) do
    max = Map.get(spell4, :channel_max_time, 0) || 0
    pulse = Map.get(spell4, :channel_pulse_time, 0) || 0
    initial = Map.get(spell4, :channel_initial_delay, 0) || 0

    if max > 0 and pulse > 0, do: div(max - initial + pulse, pulse), else: 0
  end

  @all_phases 0xFFFF_FFFF

  @doc """
  Does an effect run in `phase`? Every effect runs in a non-multiphase
  execution (phase -1); in a multiphase one, those whose phaseFlags have bit
  `phase` (0xFFFFFFFF: all).
  """
  @spec in_phase?(map(), integer()) :: boolean()
  def in_phase?(_effect, phase) when phase < 0, do: true

  def in_phase?(effect, phase) do
    case Map.get(effect, :phaseFlags, 0) do
      @all_phases -> true
      flags -> Bitwise.band(flags, Bitwise.bsl(1, phase)) != 0
    end
  end

  @effect_damage 0x08
  @target_primary 0x02

  @doc """
  Does a cast of `spell4_id` run `effect` in `phase`? As `in_phase?/2`, except that a row which strikes
  its primary target once per cast (`once_on_primary?/2`) runs in the cast's first phase only.
  """
  @spec runs_in_phase?(non_neg_integer(), map(), integer()) :: boolean()
  def runs_in_phase?(_spell4_id, _effect, phase) when phase < 0, do: true

  def runs_in_phase?(spell4_id, effect, phase) do
    in_phase?(effect, phase) and
      (not once_on_primary?(spell4_id, effect) or phase == first_phase(spell4_id))
  end

  @doc """
  Is `effect` a row of an area's sweep over one foe, which that foe takes once however many phases the sweep has?

  Such a row is aimed at the primary target alone (targetFlags 0x2) in every phase (phaseFlags 0xFFFFFFFF), in a
  spell that has a telegraph of its own and a Damage row of the same kind. In client 16042 these are the slashes of
  Whiplash and nothing else: 39167 and 39169 with their tiers, and the copies of two adventures (45191 and 45192,
  76502 and 76503). Each slash has three phases within 0.07 s. The copies 45191 and 45192 draw them, two further
  arcs in the second and third phase, so the phases are the blade's way through the cone. The parent spell casts a
  slash at each foe it took, and the tooltip says "physical damage twice": once a slash.

  An every-phase row aimed at the telegraph targets (0x4) is a hit per phase: Shred and Razor Storm, "3 times".
  Inferred from the rows, the tooltips and the retail logs (docs/design/designed-values.md); not traced in the client.
  """
  @spec once_on_primary?(non_neg_integer(), map()) :: boolean()
  def once_on_primary?(spell4_id, effect) do
    every_phase_on_primary?(effect) and Store.get_spell4_telegraphs(spell4_id) != [] and
      Enum.any?(
        Store.get_spell4_effects(spell4_id),
        &(Map.get(&1, :effectType) == @effect_damage and every_phase_on_primary?(&1))
      )
  end

  defp every_phase_on_primary?(effect),
    do:
      Map.get(effect, :targetFlags) == @target_primary and
        Map.get(effect, :phaseFlags) == @all_phases

  defp first_phase(spell4_id) do
    case Store.get_spell_phases(spell4_id) do
      [row | _] -> Map.get(row, :orderIndex, 0) || 0
      [] -> 0
    end
  end

  # SpellPhase.phaseFlags bit that marks a phase which pays the spell's innate costs.
  @phase_pays_costs 0x80

  @doc """
  The phases of multiphase `spell4` that pay its innate costs (SpellPhase orderIndex), or
  `:first` when none is marked, for the first phase that runs an effect.

  Read from the tables (inferred: the bit is not traced in the client). Of the 91 live
  multiphase spells with an innate cost, 73 mark phases with phaseFlags 0x80 and 18 mark
  none, and the marks agree with what the abilities cost:

    * Runic Healing (Spellslinger, 16 Focus) marks all four phases: 16 per heal, 64 in all;
    * Wild Barrage when surged (Spellslinger, 25 Spell Power, eleven phases) marks only
      the first: one 25 for the whole barrage (production report 642: the surged barrage
      drained the whole bar and stopped);
    * Bolt Caster (Engineer, 25 Volatility, three bolts) marks none: one 25 a cast
      (report 771: 25 per bolt);
    * Impale and Neutralize (Stalker) mark their second phase only.
  """
  @spec cost_phases(map()) :: [non_neg_integer()] | :first
  def cost_phases(spell4) do
    marked =
      for row <- Store.get_spell_phases(spell4.id),
          Bitwise.band(Map.get(row, :phaseFlags, 0) || 0, @phase_pays_costs) != 0,
          do: Map.get(row, :orderIndex, 0) || 0

    if marked == [], do: :first, else: marked
  end
end
