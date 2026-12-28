defmodule BezgelorWorld.Scripts.Housing.InterceptTheIkthians do
  @moduledoc """
  Intercept the Ikthians (challenge 745), the challenge of the Flying Saucer (plug 357): "Jump
  through the beams to prevent the Ikthians from abducting your animals", 15 in 1:30. The plug's
  Invisible Signal Point (Creature2 51066) stands at the centre of its pen, placed by
  `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`; this module is its script, and it
  runs the pen's abductions.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: four recordings, a player's
  description and the client tables):

    * Domesticated Roans (42310), Cubigs (42308) and Jabbits (42306) stand in the pen, and Ikthian
      Flying Saucers (42304) beam them up, whether anybody plays or not: a saucer appears over an
      animal with the green teleport effect its Creature2 action set plays, the Ikthian Abduction
      Beam (42401; the action set's blue hologram column, drawn up from where the unit stands)
      comes down on it, and the animal rises slowly to the saucer and is gone;
    * a player breaks a beam by being in it in the air, at the animal (under its belly, beside it or
      on its back), with a large white flash; a Jabbit is released by one break, a Cubig by two, a
      Roan by three, and a released animal counts one whatever its kind (the hint, 404792);
    * the challenge starts when a player is in a beam (one run started in a beam forming over the
      player and an animal, the others at a break), and a hint line goes to the Datachron;
    * a released animal drops out of its beam and lands near it (a Roan says "Moo?"), and the beam
      ends.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): the pen's spots and how
  many animals stand there (`spots/0`, `herd/0`), how many abductions run at once and how often a
  new one starts (`abductions/0`, `abduction_every_ms/0`), the abduction's times and heights
  (`ship_ms/0`, `reach_ms/0`, `lift_ms/0`, `rise_speed/0`, `ship_height/0`), where a player breaks
  a beam (`beam_radius/0`, `airborne/0`, `above_animal/0`) and how often (`rearm_ms/0`,
  `break_gap_ms/0`), and how a released animal lands (`drop/0`).

  Logs `[Ikthians]`.
  """
  use BezgelorWorld.Script, creature: [51_066], name: "IkthianAbductions"

  require Logger

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 745
  @controller 51_066
  @ship 42_304
  @beam 42_401
  @jabbit 42_306
  @cubig 42_308
  @roan 42_310
  @hint 404_792
  @oink 415_262
  @moo 415_263
  @datachron 23
  # VisualEffect 13884, the large white hit (Big_WTE) of Spell4 42757 "Ikthian Abduction Interrupt"
  # (its visual group 6081 on the target), with its sound.
  @flash 13_884

  # The pen's spots: offsets {dx, dy, dz} from the Flying Saucer cell's centre and ground (world
  # 1951). The pen is the trampled hay inside the cell's ring of rope fences (about 12 m from the
  # centre); the spots keep 3.9 m apart, so a player is in one beam at a time, and clear of the
  # bench and the tools north-west of the centre. Guess: no source gives the animals' places.
  @spots [
    {0.0, 0.0, 0.0},
    {3.5, 0.0, 2.0},
    {-3.0, 0.0, -2.5},
    {5.5, 0.0, -3.5},
    {-6.0, 0.0, -5.5},
    {1.5, 0.0, -6.5},
    {6.5, 0.0, 4.5},
    {-1.5, 0.0, 4.0},
    {3.0, 0.0, 7.5},
    {-7.5, 0.0, -0.5}
  ]

  # The animals and how often each comes: {Creature2 id, weight, breaks to release it}. The weights
  # are a guess, after the recordings (Roans and Cubigs nearly always, one Jabbit seen).
  @kinds [{@roan, 2, 3}, {@cubig, 2, 2}, {@jabbit, 1, 1}]

  @doc "Challenge 745."
  def challenge, do: @challenge

  @doc "The controller's Creature2 id: the Invisible Signal Point (51066)."
  def controller, do: @controller

  @doc "The Ikthian Flying Saucer (42304) and the Ikthian Abduction Beam (42401)."
  def ship, do: @ship
  def beam, do: @beam

  @doc "The hint, LocalizedText 404792: \"Break the beams once to release a jabbit, ...\"."
  def hint, do: @hint

  @doc "The animals: `{creature_id, weight, breaks}`."
  def kinds, do: @kinds

  @doc "The animals' Creature2 ids."
  def animals, do: Enum.map(@kinds, &elem(&1, 0))

  @doc "How many breaks release an animal of a kind (the hint: a Jabbit 1, a Cubig 2, a Roan 3)."
  def breaks(kind), do: Enum.find_value(@kinds, 0, fn {k, _, n} -> if k == kind, do: n end)

  @doc "The pen's spots, offsets from the cell's centre and ground."
  def spots, do: @spots

  @doc "How many animals stand in the pen (recordings: two to four in view)."
  def herd, do: 6

  @doc "How many abductions run at once (recordings: three to six saucers)."
  def abductions, do: 3

  @doc """
  How long after an abduction ends or starts the next can start: {min, max} ms (players released
  15 in 64 to 74 s, a new beam about every 4 to 5 s across the pen).
  """
  def abduction_every_ms, do: {2_000, 4_000}

  @doc "How long a gone animal's spot stays empty: {min, max} ms."
  def restock_ms, do: {2_000, 5_000}

  @doc "The saucer's warp-in before its beam comes down (ms; recordings: about 0.7 s)."
  def ship_ms, do: 700

  @doc "The beam's way down to the animal (ms; recordings: 0.4 to 0.5 s): breaks count from then."
  def reach_ms, do: 500

  @doc "When the animal leaves the ground after the beam started (ms; recordings: 1 to 2 s)."
  def lift_ms, do: 1_500

  @doc "How fast an animal rises (m/s; recordings: 0.4 to 0.7)."
  def rise_speed, do: 0.55

  @doc "How high a saucer hovers over the pen's ground: {min, max} m (recordings: 6 to 8 m)."
  def ship_height, do: {6.5, 8.0}

  @doc "How far below its saucer an animal is lost (m)."
  def lost_below, do: 1.0

  @doc "How far from a beam's middle a player is in it (m; the beam is about as wide as the animal)."
  def beam_radius, do: 1.75

  @doc "How high over the ground a player in a beam is airborne (m; a jump's rise)."
  def airborne, do: 0.6

  @doc "How far above the animal's feet a player in the air still breaks its beam (m: on its back)."
  def above_animal, do: 2.5

  @doc """
  How long after a break a player still in the same beam breaks it again (ms). A player who leaves
  the beam (lands, or steps out) breaks it again at once. Recordings: breaks on one animal 0.65 to
  2.7 s apart.
  """
  def rearm_ms, do: 1_000

  @doc "The least time between two breaks of one beam, by anybody (ms; recordings: 0.65 s)."
  def break_gap_ms, do: 500

  @doc "How long between two starts tried for a player in a beam (ms; one on cooldown is refused)."
  def start_retry_ms, do: 10_000

  @doc "A released animal drops: {ms, metres away from the pen's centre}."
  def drop, do: {500, 3.0}

  @doc "How long a released animal stays on the ground before it is gone (ms; Spell4 42757's despawn)."
  def released_ms, do: 3_000

  @doc "How often the pen is looked at (ms)."
  def tick_ms, do: 200

  # -- the pen's state ------------------------------------------------------------------

  @doc """
  An animal's height above the pen's ground `now` (m): on the ground until it is lifted, then
  rising at `rise_speed/0` up to `top`.
  """
  @spec height(map(), integer()) :: float()
  def height(%{lift_at: lift_at, top: top}, now) when is_integer(lift_at),
    do: min(max(0.0, (now - lift_at) * rise_speed() / 1000), top)

  def height(_slot, _now), do: 0.0

  @doc """
  Is a player at `position` in the beam of an abducted animal: within `beam_radius/0` of its spot
  (`spot`, on the pen's ground), its beam down (`reach_ms/0` after it started)? `:air` when the player
  is also in the air at the animal (a break), `:ground` when only under the beam (a start), else nil.
  """
  @spec in_beam(map(), {number(), number(), number()}, {number(), number(), number()}, integer()) ::
          :air | :ground | nil
  def in_beam(%{phase: :abducted, beam_at: beam_at} = slot, {px, py, pz}, {sx, gy, sz}, now)
      when now >= beam_at do
    flat = :math.sqrt((px - sx) * (px - sx) + (pz - sz) * (pz - sz))
    up = py - gy

    cond do
      flat > beam_radius() -> nil
      now < beam_at + reach_ms() -> :ground
      up >= airborne() and up <= height(slot, now) + above_animal() -> :air
      true -> :ground
    end
  end

  def in_beam(_slot, _position, _spot, _now), do: nil

  @doc """
  The breaks of one beam this tick: the players in the air in it, `inside` those who were at the last
  tick, `last` each one's last break of it and `last_any` the beam's. A player breaks it on coming
  in, or `rearm_ms/0` after their last break while staying in; two breaks are `break_gap_ms/0` apart.
  Returns the players who break it, in order, at most one per tick.
  """
  @spec breakers([integer()], MapSet.t(), map(), integer() | nil, integer()) :: [integer()]
  def breakers(in_air, inside, last, last_any, now) do
    if is_integer(last_any) and now - last_any < break_gap_ms() do
      []
    else
      in_air
      |> Enum.filter(fn p ->
        not MapSet.member?(inside, p) or now - Map.get(last, p, now - rearm_ms()) >= rearm_ms()
      end)
      |> Enum.take(1)
    end
  end

  @doc "An animal kind picked by its weight (`roll` in 0..total-1, or random)."
  @spec pick(non_neg_integer() | nil) :: non_neg_integer()
  def pick(roll \\ nil) do
    total = @kinds |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    roll = roll || :rand.uniform(total) - 1

    Enum.reduce_while(@kinds, roll, fn {kind, weight, _}, left ->
      if left < weight, do: {:halt, kind}, else: {:cont, left - weight}
    end)
  end

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(ctx) do
    now = Context.now(ctx)

    # The first animals stand in the pen at once; the first saucer comes soon after.
    {actions, slots} =
      @spots
      |> Enum.with_index()
      |> Enum.shuffle()
      |> Enum.take(herd())
      |> Enum.reduce({[], %{}}, fn {_offset, i}, {actions, slots} ->
        {spawn, slot} = graze(ctx, i)
        {actions ++ spawn, Map.put(slots, i, slot)}
      end)

    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
       {:timer, :tick, tick_ms()}
     ] ++ actions,
     %{
       slots: slots,
       next_abduction: now + between({1_000, 2_000}),
       starts: %{},
       hinted: %{}
     }}
  end

  @impl true
  def on_unload(_ctx) do
    for i <- 0..(length(@spots) - 1),
        tag <- [:animal, :ship, :beam],
        do: {:despawn, {:spawned, {tag, i}}}
  end

  @impl true
  def on_timer(:tick, _data, ctx) do
    case area(ctx) do
      %{} = area ->
        now = Context.now(ctx)
        s = Context.state(ctx)
        players = Context.players_in_range(ctx, PlugChallenges.place({0.0, 0.0, 0.0}, area), 24.0)

        {a1, s} = abduct(ctx, s, area, now)
        {a2, s} = advance_slots(ctx, s, area, now)
        {a3, s} = beams(ctx, s, area, players, now)
        {a4, s} = restock(ctx, s, now)

        {[{:timer, :tick, tick_ms()}] ++ a1 ++ a2 ++ a3 ++ a4, s}

      _ ->
        [{:timer, :tick, tick_ms()}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- abductions -----------------------------------------------------------------------

  # A new abduction when it is time, fewer than `abductions/0` run and an animal grazes.
  defp abduct(ctx, s, area, now) do
    running = Enum.count(s.slots, fn {_, slot} -> slot.phase == :abducted end)

    grazing =
      for {i, %{phase: :grazing}} <- s.slots,
          Context.spawned(ctx, {:animal, i}) != [],
          do: i

    if now >= s.next_abduction and running < abductions() and grazing != [] do
      i = Enum.random(grazing)
      {low, high} = ship_height()
      ship_h = low + :rand.uniform() * (high - low)
      {x, y, z} = PlugChallenges.place(Enum.at(@spots, i), area)

      slot =
        Map.merge(s.slots[i], %{
          phase: :abducted,
          beam_at: now + ship_ms(),
          lift_at: now + ship_ms() + lift_ms(),
          top: ship_h - lost_below(),
          lost_at:
            now + ship_ms() + lift_ms() + round((ship_h - lost_below()) / rise_speed() * 1000),
          breaks: 0,
          inside: MapSet.new(),
          last: %{},
          last_any: nil,
          beam_up: false,
          lifted: false
        })

      {[
         {:spawn, @ship, {x, y + ship_h, z},
          keep_height: true, yaw: :rand.uniform() * 2 * :math.pi(), tag: {:ship, i}}
       ],
       %{
         s
         | slots: Map.put(s.slots, i, slot),
           next_abduction: now + between(abduction_every_ms())
       }}
    else
      {[], s}
    end
  end

  # The abductions' steps: the beam comes down, the animal lifts, and an animal nobody freed is lost.
  defp advance_slots(_ctx, s, area, now) do
    Enum.reduce(s.slots, {[], s}, fn
      {i, %{phase: :abducted} = slot}, {actions, s} ->
        {x, y, z} = PlugChallenges.place(Enum.at(@spots, i), area)

        cond do
          now >= slot.lost_at ->
            Logger.debug("[Ikthians] an animal was lost at spot #{i}")
            {actions ++ gone(i), put_slot(s, i, empty(now))}

          not slot.beam_up and now >= slot.beam_at ->
            {actions ++ [{:spawn, @beam, {x, y, z}, keep_height: true, tag: {:beam, i}}],
             put_slot(s, i, %{slot | beam_up: true})}

          not slot.lifted and now >= slot.lift_at ->
            ms = max(slot.lost_at - now, 1)
            top = {x, y + slot.top, z}

            lift =
              [
                {:pose, {:spawned, {:animal, i}},
                 [{0, {x, y, z}, ahead({x, y, z}, slot.yaw)}, {ms, top, ahead(top, slot.yaw)}],
                 :still}
              ] ++
                if(slot.kind == @cubig,
                  do: [{:say, {:spawned, {:animal, i}}, {:text_id, @oink}}],
                  else: []
                )

            {actions ++ lift, put_slot(s, i, %{slot | lifted: true})}

          true ->
            {actions, s}
        end

      {i, %{phase: :released, gone_at: gone_at}}, {actions, s} when now >= gone_at ->
        {actions ++ [{:despawn, {:spawned, {:animal, i}}}], put_slot(s, i, empty(now))}

      _, acc ->
        acc
    end)
  end

  # Players in the beams: the challenge starts for one under a beam; breaks, and releases.
  defp beams(ctx, s, area, players, now) do
    Enum.reduce(s.slots, {[], s}, fn
      {i, %{phase: :abducted} = slot}, {actions, s} ->
        spot = PlugChallenges.place(Enum.at(@spots, i), area)

        where =
          for %{guid: p, position: pos} <- players,
              w = in_beam(slot, pos, spot, now),
              w != nil,
              do: {p, w}

        {starts, s} = starts(ctx, s, Enum.map(where, &elem(&1, 0)), now)
        in_air = for {p, :air} <- where, do: p
        broken = breakers(in_air, slot.inside, slot.last, slot.last_any, now)
        slot = %{slot | inside: MapSet.new(in_air)}

        case broken do
          [p] ->
            slot = %{
              slot
              | breaks: slot.breaks + 1,
                last: Map.put(slot.last, p, now),
                last_any: now
            }

            flash = [{:visual_effect, {:spawned, {:animal, i}}, @flash}]

            if slot.breaks >= breaks(slot.kind) do
              Logger.debug("[Ikthians] #{p} released a #{slot.kind} at spot #{i}")

              {actions ++ starts ++ flash ++ release(ctx, i, slot, spot, area, p, now),
               put_slot(s, i, released(slot, now))}
            else
              {actions ++ starts ++ flash, put_slot(s, i, slot)}
            end

          [] ->
            {actions ++ starts, put_slot(s, i, slot)}
        end

      _, acc ->
        acc
    end)
  end

  # Under a beam: the challenge starts for a player it does not run for (tried again only after
  # `start_retry_ms/0`, as one on cooldown is refused), and its hint goes to the Datachron once a run.
  defp starts(ctx, s, players, now) do
    Enum.reduce(players, {[], s}, fn p, {actions, s} ->
      case Context.challenge(ctx, p, @challenge) do
        nil ->
          if now - Map.get(s.starts, p, now - start_retry_ms()) >= start_retry_ms(),
            do:
              {actions ++ [{:challenge, p, :start, @challenge}],
               %{s | starts: Map.put(s.starts, p, now)}},
            else: {actions, s}

        %{ends_at: ends_at} ->
          if Map.get(s.hinted, p) == ends_at,
            do: {actions, s},
            else: {actions ++ hint_line(ctx, p), %{s | hinted: Map.put(s.hinted, p, ends_at)}}
      end
    end)
  end

  # The animal is released: it counts for the player who broke its beam last; it drops to the
  # ground, the beam ends and the saucer leaves.
  defp release(ctx, i, slot, {x, y, z}, area, player, _now) do
    {cx, _cy, cz} = PlugChallenges.place({0.0, 0.0, 0.0}, area)
    {ms, away} = drop()
    {dx, dz} = outward(x - cx, z - cz)
    landing = {x + dx * away, y, z + dz * away}
    hanging = {x, y + height(slot, Context.now(ctx)), z}

    bark =
      case slot.kind do
        @roan -> [{:say, {:spawned, {:animal, i}}, {:text_id, @moo}}]
        @cubig -> [{:say, {:spawned, {:animal, i}}, {:text_id, @oink}}]
        _ -> []
      end

    # (It counts for a run that began with this very jump too; for a player without one it does nothing.)
    [
      {:challenge, player, {:advance, 1}, @challenge},
      {:pose, {:spawned, {:animal, i}},
       [{0, hanging, ahead(hanging, slot.yaw)}, {ms, landing, ahead(landing, slot.yaw)}], :still},
      {:despawn, {:spawned, {:beam, i}}},
      {:despawn, {:spawned, {:ship, i}}}
    ] ++ bark
  end

  # A point 1 m ahead of a position, level, for a unit turned `yaw` (forward is -z at yaw 0).
  defp ahead({x, y, z}, yaw), do: {x - :math.sin(yaw), y, z - :math.cos(yaw)}

  defp outward(dx, dz) do
    d = :math.sqrt(dx * dx + dz * dz)
    if d < 0.5, do: {1.0, 0.0}, else: {dx / d, dz / d}
  end

  # New animals on the empty spots, once their time has come, up to `herd/0`.
  defp restock(ctx, s, now) do
    standing = Enum.count(s.slots, fn {_, slot} -> slot.phase != :empty end)

    free =
      for {i, %{phase: :empty, until: until}} <- s.slots, now >= until, do: i

    unused = Enum.to_list(0..(length(@spots) - 1)) -- Map.keys(s.slots)

    herd = herd()

    case Enum.shuffle(free ++ unused) do
      [i | _] when standing < herd ->
        {spawn, slot} = graze(ctx, i)
        {spawn, put_slot(s, i, slot)}

      _ ->
        {[], s}
    end
  end

  defp graze(ctx, i) do
    kind = pick()
    yaw = :rand.uniform() * 2 * :math.pi()

    spawn =
      case area(ctx) do
        %{} = area ->
          [
            {:spawn, kind, PlugChallenges.place(Enum.at(@spots, i), area),
             keep_height: true,
             yaw: yaw,
             tag: {:animal, i},
             script_data: Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug, :area])}
          ]

        _ ->
          []
      end

    {spawn, %{phase: :grazing, kind: kind, yaw: yaw}}
  end

  defp gone(i),
    do: [
      {:despawn, {:spawned, {:animal, i}}},
      {:despawn, {:spawned, {:beam, i}}},
      {:despawn, {:spawned, {:ship, i}}}
    ]

  defp released(slot, now),
    do: %{phase: :released, kind: slot.kind, yaw: slot.yaw, gone_at: now + released_ms()}

  defp empty(now), do: %{phase: :empty, until: now + between(restock_ms())}
  defp put_slot(s, i, slot), do: %{s | slots: Map.put(s.slots, i, slot)}

  defp hint_line(ctx, player) do
    case BezgelorData.get_text(@hint) do
      {:ok, text} ->
        [
          {:packet, player,
           %ServerChat{channel_type: @datachron, text: text, unit_id: ctx.owner || 0}}
        ]

      :error ->
        []
    end
  end

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]

  defp between({low, high}), do: low + :rand.uniform(high - low + 1) - 1
end

defmodule BezgelorWorld.Scripts.Housing.IkthianAnimal do
  @moduledoc """
  A Domesticated Roan, Cubig or Jabbit of the Flying Saucer's pen (Creature2 42310, 42308, 42306),
  spawned by `BezgelorWorld.Scripts.Housing.InterceptTheIkthians`: it stands where it is put, never
  fights and cannot be hurt; the pen's script lifts it and drops it.
  """
  use BezgelorWorld.Script, creature: [42_306, 42_308, 42_310], name: "IkthianAnimal"

  @impl true
  def on_load(_ctx) do
    [
      {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]
  end
end

defmodule BezgelorWorld.Scripts.Housing.IkthianSaucer do
  @moduledoc """
  An Ikthian Flying Saucer or its Abduction Beam (Creature2 42304, 42401) over the Flying Saucer's
  pen, spawned by `BezgelorWorld.Scripts.Housing.InterceptTheIkthians`: they hover where they are
  put, cannot be targeted, and never fight.
  """
  use BezgelorWorld.Script, creature: [42_304, 42_401], name: "IkthianSaucer"

  @impl true
  def on_load(_ctx) do
    [
      {:set_flags, :self,
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, :self, false}
    ]
  end
end
