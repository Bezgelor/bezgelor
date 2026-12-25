defmodule BezgelorWorld.Cinematic.FallenStars do
  @moduledoc """
  The closing scene of "Fallen Stars" (9621 for the Exiles, 9618 for the Dominion, The Defile;
  `BezgelorWorld.Scripts.FallenStars`): the band is introduced on the camp's stage, one singer after another, and last the
  lead the player chose. One module for each lead, since a script names a cinematic by its module (`module/1`).

  A recording of the released game shows the Exiles' with Morgano
  ([Sajjuuk, 2015](https://www.youtube.com/watch?v=mY0718xJaSU&t=4687), 1:18:07 to 1:19:02). From there: which camera is on
  when, when each text shows, when the spotlights and bursts come (to half a second), who stands where in the crowd (but for Belle Walker), and
  that the player dances in it. The first 8 s of the Dominion's are in
  [another one](https://www.youtube.com/watch?v=JLU3iURt52M) (2014) and keep the same times.

  From the client's tables:

    * the cast: the creatures named "GC133 - Cinematic Spawn", and for the Dominion "q9618 - Cinematic Spawn" and "Q9618
      Vignette Finale NPC". Their dances are their own action sets (Creature2ActionSet), which the client plays from the
      moment they are there: the solo of each singer begins after 3.9, 9.5, 20 and 28 s (4, 9, 20 and 28 s), the scene's own
      clock, and the cuts of the recording fall on it;
    * the places: the WorldLocation2 rows of the stages (47080 to 47084; 46796 to 46800) and of the crowds (49078, 49080 to
      49084; 49067 to 49072). Projected along the cameras the Exiles' lie where the recording shows the people;
    * the cameras: Spline2 21623 to 21630 and 21632, all at twice their pace, which the zoom in the still ones and
      the length of the flights give; 21612 to 21619 and 21621 are their like at the Dominion's stage, and each still one
      has one singer's place in the middle.

  Its music is the lead's, an aura the script puts on the player as the scene starts. VisualEffect 21853, with which other
  scenes mute the game's audio, is left out: in the client's sound banks its SoundEvent (41255) mutes the bus of the
  quest's music too.

  Derived: the effects of the bursts (VisualEffect 24222) and of the player's dance (43356, what half of the crowd's action
  sets play), by their looks. Guesses: which woman of the Exiles' crowd is Belle Walker; who stands
  where in the Dominion's crowd, as their like do in the Exiles'; and the number of both scenes, 133 (the "GC133" of the
  Exiles' cast's names), which the client's Cinematic table does not have.
  """
  alias BezgelorWorld.Cinematic

  import BezgelorWorld.Cinematic, except: [packets: 2]

  # ms after the scene starts
  @duration 54_800
  @fade 800
  @camera_pace 2.0

  @spotlight 65_305
  @burst 24_222
  @dance 43_356

  # The announcement before the first singer.
  @introducing {637_145, 2_000, 4_900}

  @lead_in 38_000
  @lead_light {36_900, 42_200}
  @lead_text {38_100, 42_000}

  # `cameras`: when each comes on, and its spline. `singers`: Creature2, place and yaw, text with its times, spotlight on
  # and off, burst. `crowd`: Creature2, place and yaw.
  @sides %{
    exile: %{
      cameras: [
        {0, 21_623},
        {4_100, 21_627},
        {9_300, 21_628},
        {15_500, 21_624},
        {20_000, 21_629},
        {28_000, 21_630},
        {36_000, 21_625},
        {41_000, 21_632},
        {46_700, 21_626}
      ],
      singers: [
        # Miss Starlight, Miss Silverglow, Miss Moonbeam, Miss Sunbeam
        {65_358, {3999.942, -935.974, -4411.854}, -2.249, {615_437, 4_900, 7_900}, {3_400, 8_900},
         4_900},
        {65_359, {3995.961, -935.978, -4415.004}, 3.128, {615_438, 9_600, 12_600},
         {8_900, 17_200}, 9_400},
        {65_356, {3990.532, -935.977, -4408.093}, 2.82, {615_395, 20_000, 23_000},
         {19_400, 28_000}, 19_900},
        {65_357, {3991.215, -935.974, -4413.074}, -2.237, {615_436, 28_000, 31_000},
         {27_400, 37_400}, 27_900}
      ],
      lead: {{3995.212, -935.974, -4409.966}, -2.761},
      # Avra Darkos and a Mordesh, Belle Walker and an Exile, and Krag Studrok beside the player.
      crowd: [
        {68_442, {3992.472, -936.591, -4402.106}, 2.996},
        {68_446, {3991.685, -936.705, -4400.93}, -0.193},
        {68_443, {4001.368, -936.591, -4404.685}, -1.476},
        {68_447, {4002.646, -936.591, -4405.33}, 2.296},
        {68_444, {3997.882, -936.625, -4399.397}, -1.199}
      ],
      player: {{4000.033, -936.579, -4400.179}, 1.548}
    },
    dominion: %{
      cameras: [
        {0, 21_616},
        {4_100, 21_612},
        {9_300, 21_613},
        {15_500, 21_617},
        {20_000, 21_614},
        {28_000, 21_615},
        {36_000, 21_618},
        {41_000, 21_619},
        {46_700, 21_621}
      ],
      singers: [
        # Jingo, Jango, Hongo, Wingo
        {65_327, {4145.366, -928.912, -4449.283}, 2.213, {614_821, 4_900, 7_900}, {3_400, 8_900},
         4_900},
        {65_330, {4150.77, -928.912, -4450.535}, 2.326, {614_822, 9_600, 12_600}, {8_900, 17_200},
         9_400},
        {65_336, {4154.594, -928.912, -4439.955}, 2.485, {614_823, 20_000, 23_000},
         {19_400, 28_000}, 19_900},
        {65_333, {4156.11, -928.912, -4444.914}, 2.367, {614_824, 28_000, 31_000},
         {27_400, 37_400}, 27_900}
      ],
      lead: {{4150.624, -928.945, -4444.79}, 2.347},
      # Artemis Zin and a Mechari, Huntress Kezzia and a Cassian, and Krag Studrok beside the player.
      crowd: [
        {68_432, {4149.699, -937.847, -4441.417}, 2.49},
        {68_435, {4149.599, -938.07, -4440.134}, 0.598},
        {68_433, {4144.128, -937.847, -4448.383}, 2.346},
        {68_436, {4142.29, -936.876, -4447.685}, -1.535},
        {68_431, {4143.174, -938.083, -4442.759}, -2.44}
      ],
      player: {{4144.939, -937.847, -4441.597}, 1.196}
    }
  }

  # The lead's Creature2 of the choice => the side, the module, the scene's creature, and the text that names them.
  @leads %{
    65_070 => {:exile, __MODULE__.Morgano, 65_071, 615_441},
    65_072 => {:exile, __MODULE__.Nicette, 65_073, 615_439},
    65_074 => {:exile, __MODULE__.Guyen, 65_075, 615_442},
    63_620 => {:dominion, __MODULE__.Ravar, 63_630, 614_832},
    64_909 => {:dominion, __MODULE__.Berkof, 64_912, 614_831},
    64_914 => {:dominion, __MODULE__.Ambar, 64_910, 614_828}
  }

  @doc "The scene with the lead chosen by speaking with `creature_id`."
  def module(creature_id), do: @leads |> Map.fetch!(creature_id) |> elem(1)

  @doc "The scene's creature of the lead chosen by speaking with `creature_id`."
  def lead(creature_id), do: @leads |> Map.fetch!(creature_id) |> elem(2)

  @doc "Every one of the scenes."
  def modules, do: for({_creature_id, {_side, module, _lead, _text}} <- @leads, do: module)

  @doc "How long it lasts (ms)."
  def duration_ms, do: @duration

  @doc false
  def scene(creature_id) do
    {side, _module, lead, text} = Map.fetch!(@leads, creature_id)
    %{lead: {lead_at, lead_yaw}, player: {player_at, player_yaw}} = side = @sides[side]
    {text_on, text_off} = @lead_text

    new(id: 133, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 750, 0, 1000))
    |> end_transition(transition(@duration - @fade, 0x0, 0, @fade, 0, 1000))
    |> each(side.singers, &singer/2)
    |> each(side.crowd, fn {creature, at, yaw}, c ->
      add_actor(c, actor(creature, 0x6, yaw, at))
    end)
    # (creature 0 is a copy of the player)
    |> add_actor(actor(0, 0x7, player_yaw, player_at), [visual_effect(@dance)])
    |> light(lead_at, @lead_light)
    |> late_actor(lead, lead_yaw, lead_at, @lead_in, [visual_effect(@burst, 0, delay: @lead_in)])
    |> subtitle(@introducing)
    |> each(side.singers, fn {_, _, _, text, _, _}, c -> subtitle(c, text) end)
    |> add_text(text, text_on, text_off)
    |> each(side.cameras, fn {at, spline}, c ->
      add_camera(
        c,
        spline_camera(spline, 0, at, @camera_pace) |> camera_transition(at, 0, 1500, 0, 1500)
      )
    end)
  end

  defp each(c, list, fun), do: Enum.reduce(list, c, fun)
  defp subtitle(c, {text, from, to}), do: add_text(c, text, from, to)

  defp singer({creature, at, yaw, _text, light, burst}, c) do
    c
    |> add_actor(actor(creature, 0x6, yaw, at), [visual_effect(@burst, 0, delay: burst)])
    |> light(at, light)
  end

  defp light(c, at, {on, off}) do
    light = actor(@spotlight, 0x6, nil, at, delay: on)
    c |> add_actor(light) |> actor_visibility(light, off, true)
  end

  # (a delayed actor can only turn once it is there)
  defp late_actor(c, creature, yaw, at, delay, visuals) do
    actor = actor(creature, 0x6, nil, at, delay: delay)

    c
    |> add_actor(actor, visuals)
    |> add_keyframes(%BezgelorProtocol.Packets.World.ServerCinematicActorAngle{
      delay: delay,
      unit_id: actor.unit_id,
      angle: yaw
    })
  end

  for {creature_id, {_side, module, _lead, _text}} <- @leads do
    defmodule module do
      @moduledoc false
      @behaviour Cinematic
      @creature_id creature_id

      @impl true
      def name, do: "FallenStars." <> (__MODULE__ |> Module.split() |> List.last())

      @impl true
      def build(_viewer), do: BezgelorWorld.Cinematic.FallenStars.scene(@creature_id)
    end
  end
end
