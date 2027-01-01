defmodule BezgelorWorld.Scripts.MalgraveTrail.Caravan do
  @moduledoc """
  The caravan of the Malgrave Trail as pure functions: its members, its three resources (food, water, kurg feed), its fatigue, what
  the Paths of the group change, and what a minute on the road or at a camp costs.

  The numbers are the `caravan` block of `malgrave-trail.json` (`tools/research/malgrave.py`, each labelled there). What the client and the
  archive settle: 30 citizens and 3 kurg, the three resources and the Protostar prices in them (10 or 25 of each), fatigue that rises
  and kills when the resources run out, no kurg feed slows the kurg to 75 percent (Spell4 27679, derived), the Paths' buffs
  (Soldier: armed members, Scientist: caravan health, Settler: higher caps, Explorer: less fatigue, a faster caravan), the Reloaded
  tuning (+10 percent speed, +15 percent armed members, Settler bonus doubled, fatigue recovered faster while camping). The rates
  are designed (guess).

  State (a map): `members`, `food`, `water`, `feed` (floats), `fatigue` (0 to 100), `lost` (members lost, by reason), `paths`
  (players per Path), `buffs` (names), `clock` (seconds of the road).
  """

  @resources ~w(food water feed)a

  @doc "The resources."
  def resources, do: @resources

  @doc "A caravan at the start of the road; `paths` is `%{path_id => players}` (Soldier 0, Settler 1, Scientist 2, Explorer 3)."
  def new(cfg, paths \\ %{}) do
    %{
      members: cfg["members"],
      food: cfg["start"]["food"] / 1,
      water: cfg["start"]["water"] / 1,
      feed: cfg["start"]["feed"] / 1,
      fatigue: 0.0,
      lost: %{},
      paths: paths,
      buffs: [],
      clock: 0.0,
      carry: 0.0
    }
  end

  @doc "A new group composition (players join or leave)."
  def set_paths(c, paths), do: %{c | paths: paths}

  @doc "Players of a Path."
  def players(c, path), do: Map.get(c.paths, path, 0)

  @doc "The cap of each resource: the base cap plus the Settlers' bonus (Reloaded doubled it)."
  def cap(c, cfg), do: cfg["cap"] + cfg["paths"]["settler_cap"] * players(c, 1) * cfg["reloaded"]["settler_factor"]

  @doc "Add `n` of a resource (never above the cap, never below 0)."
  def add(c, cfg, resource, n) when resource in @resources do
    Map.put(c, resource, max(0.0, min(Map.fetch!(c, resource) + n, cap(c, cfg))))
  end

  @doc "The amount of a resource, whole units."
  def amount(c, resource), do: trunc(Map.fetch!(c, resource))

  @doc "Is there at least `n` of each resource?"
  def can_pay?(c, n), do: Enum.all?(@resources, &(amount(c, &1) >= n))

  @doc "Pay `n` of each resource."
  def pay(c, n), do: Enum.reduce(@resources, c, fn r, c -> Map.update!(c, r, &max(&1 - n, 0.0)) end)

  @doc "Resources at zero."
  def empty(c), do: Enum.filter(@resources, &(Map.fetch!(c, &1) <= 0.0))

  @doc "A buff by name (`reinforced`: Nelly's reinforcements)."
  def buff(c, name), do: %{c | buffs: Enum.uniq([name | c.buffs])}

  @doc "Take `n` off the fatigue (never below 0): Hellrose Nectar."
  def ease(c, n), do: %{c | fatigue: max(c.fatigue - n, 0.0)}

  @doc "Lose `n` members for `reason` (absorbed in part by the Scientists' caravan health and, for attacks, the armed members)."
  def lose(c, cfg, n, reason) do
    n = min(c.members, scaled_loss(c, cfg, n, reason))
    %{c | members: c.members - n, lost: Map.update(c.lost, reason, n, &(&1 + n))}
  end

  # Attacks (`ambush`, `swarm`, `chompacabra`, `thief`) are met by armed members: Soldiers arm them, Nelly's reinforcements add to it.
  # The Scientists' caravan health softens every loss. The result is rounded up so a loss is never zero.
  defp scaled_loss(c, cfg, n, reason) do
    p = cfg["paths"]
    reload = cfg["reloaded"]

    armed =
      if reason in ["ambush", "swarm", "chompacabra", "thief", "event"],
        do: p["soldier_defence"] * players(c, 0) * reload["armed_factor"] + if("reinforced" in c.buffs, do: p["reinforced_defence"], else: 0.0),
        else: 0.0

    health = p["scientist_health"] * players(c, 2)
    factor = max(1.0 - armed - health, p["min_loss_factor"])
    ceil_int(n * factor)
  end

  defp ceil_int(x), do: x |> Float.ceil() |> trunc()

  @doc "The speed of the caravan (a factor of the base speed): Reloaded's +10 percent, the Explorers', and the kurg without feed (Spell4 27679: 75 percent)."
  def speed(c, cfg) do
    p = cfg["paths"]
    base = cfg["reloaded"]["speed_factor"] * (1.0 + p["explorer_speed"] * players(c, 3))
    if c.feed <= 0.0, do: base * cfg["no_feed_speed"], else: base
  end

  @doc """
  `dt` seconds on the road (`mode`: `:travel`, `:halt` for an event on the road or a destination's event, `:camp`). Returns the caravan
  and the losses `[{reason, members}]` of this step. Resources are eaten in proportion to the members left, fatigue rises on
  the road and falls at a camp, members die when food or water is out or fatigue is at 100.
  """
  def tick(c, cfg, dt, mode) do
    share = c.members / max(cfg["members"], 1)
    mult = if mode == :camp, do: cfg["camp_consumption"], else: 1.0
    per = cfg["per_minute"]

    c =
      Enum.reduce(@resources, c, fn r, c ->
        Map.update!(c, r, &max(&1 - per[to_string(r)] * share * mult * dt / 60.0, 0.0))
      end)

    c = %{c | fatigue: fatigue(c, cfg, dt, mode), clock: c.clock + dt}
    starving = Enum.filter([:food, :water], &(Map.fetch!(c, &1) <= 0.0))
    exhausted = c.fatigue >= 100.0

    {c, losses} =
      cond do
        starving != [] -> hunger(c, cfg, dt, "hunger")
        exhausted -> hunger(c, cfg, dt, "exhaustion")
        true -> {c, []}
      end

    {c, losses}
  end

  defp fatigue(c, cfg, dt, mode) do
    f = cfg["fatigue"]
    p = cfg["paths"]
    empty? = empty(c) != []

    delta =
      case mode do
        :camp -> -f["camp_per_minute"] * cfg["reloaded"]["camp_factor"] * dt / 60.0
        :halt -> f["travel_per_minute"] * f["halt_factor"] * dt / 60.0 * (1.0 - p["explorer_fatigue"] * players(c, 3)) * if(empty?, do: f["empty_factor"], else: 1.0)
        :travel -> f["travel_per_minute"] * dt / 60.0 * (1.0 - p["explorer_fatigue"] * players(c, 3)) * if(empty?, do: f["empty_factor"], else: 1.0)
      end

    (c.fatigue + delta) |> max(0.0) |> min(100.0)
  end

  # One member per `death_every_s` seconds of hunger or exhaustion: a fraction is carried in `lost_clock`.
  defp hunger(c, cfg, dt, reason) do
    carry = c.carry + dt / cfg["death_every_s"]
    whole = trunc(carry)
    c = %{c | carry: carry - whole}

    if whole > 0 and c.members > 0 do
      c = lose(c, cfg, whole, reason)
      {c, [{reason, whole}]}
    else
      {c, []}
    end
  end

  @doc """
  The medal objectives that a caravan with this many members fails: bronze below 1, silver below 20, gold below 30
  ([WF] the medals of the Malgrave Trail: bronze 1 survivor, silver 20, gold all 30).
  """
  def failed_medals(c, cfg) do
    for {tier, need} <- cfg["medal_members"], c.members < need, do: tier
  end

  @doc "Members left behind by a teleporter that carries `cap` of them at most (they stay in the desert: lost)."
  # (Not a death the Scientists could soften: exactly down to the cap.)
  def cap_members(c, cap) when is_integer(cap) and c.members > cap,
    do: %{c | members: cap, lost: Map.update(c.lost, "left_behind", c.members - cap, &(&1 + c.members - cap))}

  def cap_members(c, _cap), do: c

  @doc "The Paths of a list of player views (`path`: Soldier 0, Settler 1, Scientist 2, Explorer 3) as `%{path => players}`."
  def paths_of(players) do
    players |> Enum.map(&Map.get(&1, :path)) |> Enum.filter(&is_integer/1) |> Enum.frequencies()
  end
end
