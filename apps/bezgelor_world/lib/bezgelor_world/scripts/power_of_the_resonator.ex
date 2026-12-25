defmodule BezgelorWorld.Scripts.PowerOfTheResonator do
  @moduledoc """
  "ANALYSIS: Power of the Resonator" (Scientist path mission 3242, the Defile): the Power Infuser of Sonic Plaza.

  The client's tables hold the chain. Four Resonator Tower Controllers (56558) are scanned; then two
  Eldan Generator Controllers (56563, 64849) appear (visibility 31856) and are scanned; then the
  Power Infuser Control Panel (56579) can be used (32902). With the mission done the panel opens a
  keypad (63147, ClientSideInteraction 1037, code 179; the client checks it), and the hints of the
  Resonator's Data Screens (56569) give that code: three digits, for which 179 is the only answer.
  The right code brings two Power Augmentors (63306) in on the pillars beside the panel (their
  action set 3553 builds them up out of the air in 5 s), an invisible unit (63311) casts Amplified
  Augmentation (72998, a 9 m circle on friends, 2 s), which gives Augmented Strength (75430) for up
  to half an hour, and the Augmentors go (75447).

  The steps themselves are `Path.Scientist` (the scans), `Zone.VisibilityGates` (the controllers) and
  `Zone.ClientSideInteractions` (the keypad); this script says the lines and plays the infuser.

  Designed (docs/design/designed-values.md, "Power of the Resonator"): the panel is the seventh of
  the mission's seven scans; the places are the archive's and the map's; the caster stands midway
  between the Augmentors; the panel's lines and the hints are whispers, a hint when a scientist with
  the mission done comes within 12 m of a screen's foot, and which screen has which hint is a guess.
  No recording shows any of it.
  """
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.PlayerPaths

  # "Mission 3242 is complete", the condition of the panel's keypad (prerequisiteIdActivateSpell00).
  @done 26_292

  @doc "Has the player done the mission? (`ctx`: `BezgelorWorld.Script.Context`)"
  def done?(ctx, player) do
    case ctx.z.player_info[player] do
      %{} = info ->
        view = info |> PlayerPaths.unit_view() |> Map.put_new(:path_missions, %{})
        Prerequisite.met?(@done, view)

      _ ->
        false
    end
  end

  defmodule Panel do
    @moduledoc "The Power Infuser Control Panel (`BezgelorWorld.Scripts.PowerOfTheResonator`)."
    use BezgelorWorld.Script, creature: [56_579]

    alias BezgelorWorld.Scripts.PowerOfTheResonator

    # "Power Infuser is offline. This device requires more power." / "... is online. Please enter code to activate."
    @offline 619_607
    @online 619_609

    @augmentor 63_306
    @augmentors [
      {{4385.232, -964.88, -4800.068}, -2.309},
      {{4413.724, -964.83, -4774.121}, 0.832}
    ]
    @caster 63_311
    @caster_at {4399.48, -972.74, -4787.09}
    @augmentation 72_998
    @derez 75_447
    # Action set 3553's build-up (VisualEffect 43231, 5000 ms), the cast's 2000 ms, and the 2000 ms the
    # Augmentors' own end (75447) takes.
    @built_ms 5_000
    @cast_ms 2_000
    @derez_ms 2_000

    @impl true
    def on_load(_ctx), do: {[], %{running: false}}

    @impl true
    def on_activate(%{guid: player}, unit, :scan, ctx), do: [line(player, unit, ctx)]

    def on_activate(%{guid: player}, unit, kind, ctx) when kind in [:activate, :plain] do
      cond do
        # Only the keypad's spell succeeding is the right code: a plain use has none.
        kind == :plain or not PowerOfTheResonator.done?(ctx, player) -> [line(player, unit, ctx)]
        state(ctx).running -> :ok
        true -> {infuse(), %{running: true}}
      end
    end

    def on_activate(_player, _unit, _kind, _ctx), do: :ok

    @impl true
    def on_timer(:built, _data, _ctx),
      do: [
        {:cast, {:spawned, :caster}, @augmentation, {:spawned, :caster}},
        {:timer, :infused, @cast_ms + 500}
      ]

    def on_timer(:infused, _data, _ctx),
      do:
        for(
          tag <- [:augmentor_0, :augmentor_1],
          do: {:cast, {:spawned, tag}, @derez, {:spawned, tag}}
        ) ++
          [{:timer, :over, @derez_ms}]

    def on_timer(:over, _data, _ctx),
      do:
        {for(tag <- [:augmentor_0, :augmentor_1, :caster], do: {:despawn, {:spawned, tag}}),
         %{running: false}}

    defp infuse do
      augmentors =
        for {{place, yaw}, tag} <- Enum.zip(@augmentors, [:augmentor_0, :augmentor_1]),
            do: {:spawn, @augmentor, place, tag: tag, yaw: yaw, keep_height: true}

      augmentors ++
        [
          {:spawn, @caster, @caster_at, tag: :caster, keep_height: true},
          {:timer, :built, @built_ms}
        ]
    end

    defp line(player, unit, ctx) do
      text = if PowerOfTheResonator.done?(ctx, player), do: @online, else: @offline
      {:whisper, unit.guid, player, {:text_id, text}}
    end
  end

  defmodule Screens do
    @moduledoc "The Resonator Data Screens and their hints (`BezgelorWorld.Scripts.PowerOfTheResonator`)."
    # (A screen hangs 8 m over the floor: the sphere is about its foot.)
    use BezgelorWorld.Script, creature: [56_569], range: 12.0, range_height: -8.0

    alias BezgelorWorld.Scripts.PowerOfTheResonator

    # The screens' QuestChecklistIdx (6 to 9, captured) => what each says.
    @hints %{6 => 619_616, 7 => 619_610, 8 => 619_612, 9 => 619_614}

    @doc "Checklist index of a screen => LocalizedText of its hint."
    def hints, do: @hints

    @doc "A hint as one chat line: the client's text writes its line break as a backslash and an n."
    def one_line(text_id) do
      case BezgelorData.get_text(text_id) do
        {:ok, text} -> text |> String.replace("\\n", " ") |> String.trim()
        _ -> ""
      end
    end

    @impl true
    def on_enter_range(%{guid: player}, ctx) do
      with %{spawn_def: %{quest_checklist_idx: index}} <-
             ctx.z.zone_creatures.creatures[ctx.owner],
           hint when is_integer(hint) <- @hints[index],
           true <- PowerOfTheResonator.done?(ctx, player) do
        [{:whisper, :self, player, one_line(hint)}]
      else
        _ -> :ok
      end
    end
  end
end
