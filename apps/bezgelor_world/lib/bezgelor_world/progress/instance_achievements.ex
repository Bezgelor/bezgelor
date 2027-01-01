defmodule BezgelorWorld.Progress.InstanceAchievements do
  @moduledoc """
  The scripted achievements (Achievement type 12: the client's row names no counter, only a text) of dungeons, raids,
  adventures and expeditions that the instance's public event settles.

  A text such as "You defeated Seek-N-Slaughter without any of the Bomb-O-Tron exploding" (5690) says what the client's
  own challenge of the run says ("Defuse the Situation", PublicEventObjective 4517 of event 667), and the instance's
  script already judges that challenge. So a rule here names the event and

    * `{:objective, id}`: the challenge or goal: awarded to the event's members when it succeeds. A challenge the event
      holds unless it is lost succeeds with the event, so its achievement comes at the end of the run;
    * `{:objective, id, encounter}`: the event's success with that challenge done and the boss the text names defeated
      (an encounter id of the instance's data; Sanctuary of the Swordmaiden is won with one wing left out);
    * `:complete`: the event's success;
    * `{:medal, tier}`: the event's success with that medal (1 bronze, 2 silver, 3 gold) or a better one;
    * `{:run, minutes, deathless?}`: the event's success in under `minutes` (nil: any time) and, with `deathless?`,
      with no death of anybody who took part.

  The difficulty is the one the text says or, where it says none, the one the achievement's category stands under
  ("Normal Mode", "Prime Mode"; veteran and Prime are the same instance difficulty); `:any` where neither does.

  Only challenges a script can lose or has to earn are listed. A challenge nothing judges yet would be given to every
  group; those achievements, and the ones whose text no public event follows, are listed in
  docs/design/designed-values.md ("Scripted achievements of instances").
  """

  @typedoc "What settles an achievement (see the module's description)."
  @type condition ::
          :complete
          | {:objective, pos_integer()}
          | {:objective, pos_integer(), String.t()}
          | {:medal, 1..3}
          | {:run, pos_integer() | nil, boolean()}

  @type rule :: {pos_integer(), :normal | :veteran | :any, condition()}

  @bronze 1
  @silver 2
  @gold 3

  # Stormtalon's Lair (145), Skullcano (148), Ruins of Kel Voreth (161), Sanctuary of the Swordmaiden (166),
  # Protogames Academy (667), Ultimate Protogames (594).
  @dungeons %{
    145 => [
      {2273, :normal, {:objective, 842}},
      {2274, :veteran, {:objective, 842}},
      {2275, :veteran, {:objective, 2380, "blade_wind"}},
      {2276, :veteran, {:objective, 2381, "aethros"}},
      {2277, :veteran, {:objective, 2382, "stormtalon"}}
    ],
    148 => [
      {2238, :normal, {:objective, 840}},
      {2239, :veteran, {:objective, 840}},
      {2234, :veteran, {:objective, 941, "tugga"}},
      {2235, :veteran, {:objective, 943, "octog"}},
      {2236, :veteran, {:objective, 942, "thunderfoot"}},
      {2237, :veteran, {:objective, 944, "mordechai"}}
    ],
    161 => [
      {2254, :normal, {:objective, 845}},
      {2255, :veteran, {:objective, 845}},
      {2256, :veteran, {:objective, 975, "grond"}},
      {2257, :veteran, {:objective, 976, "drokk"}},
      {2258, :veteran, {:objective, 977, "trogun"}}
    ],
    166 => [
      {2732, :normal, {:objective, 1506}},
      {2733, :veteran, {:objective, 1506}},
      {2727, :veteran, {:objective, 2384, "rayna"}},
      {2728, :veteran, {:objective, 2387, "selene"}},
      {2729, :veteran, {:objective, 2385, "ondu"}},
      {2730, :veteran, {:objective, 2383, "shallaos"}},
      {2731, :veteran, {:objective, 2386, "skash"}}
    ],
    667 => [
      {5660, :normal, {:objective, 4436}},
      {5661, :normal, {:objective, 4437, "invulnotron"}},
      {5662, :normal, {:objective, 4438, "gromka"}},
      {5663, :normal, {:objective, 4439, "iruki"}},
      {5685, :normal, {:objective, 4487, "wrathbone"}},
      {5690, :normal, {:objective, 4517, "seek_n_slaughter"}},
      {5691, :normal, {:objective, 4518, "icebox"}},
      {5692, :normal, {:objective, 4519, "super_invulnotron"}},
      # (6218, 6219 and 6220: the script does not judge 4930, 4931 and 4932)
      {6215, :veteran, {:objective, 4933, "seek_n_slaughter"}},
      {6216, :veteran, {:objective, 4934, "icebox"}},
      {6217, :veteran, {:objective, 4935, "super_invulnotron"}},
      {6221, :veteran, {:objective, 4936, "wrathbone"}},
      {6222, :veteran, {:objective, 5156}}
    ],
    594 => [
      # Break Room
      {5955, :any, {:objective, 2680}},
      {5957, :any, {:objective, 3205}},
      {5960, :any, {:objective, 3210}},
      {5961, :any, {:objective, 3207}},
      {5962, :any, {:objective, 3206}},
      # Employee Cafeteria
      {5944, :any, {:objective, 2671}},
      {5946, :any, {:objective, 3148}},
      {5947, :any, {:objective, 3149}},
      {5948, :any, {:objective, 3150}},
      {5949, :any, {:objective, 3151}},
      {5950, :any, {:objective, 3152}},
      # Intern Disposal Facility 74
      {5965, :any, {:objective, 2675}},
      {5967, :any, {:objective, 2878}},
      {5970, :any, {:objective, 2882}},
      {5971, :any, {:objective, 2884}},
      # Elemental Hospital
      {5894, :any, {:objective, 2674}},
      {5896, :any, {:objective, 2885}},
      {5899, :any, {:objective, 2888}},
      {5902, :any, {:objective, 2890}},
      # The Prototentiary
      {5905, :any, {:objective, 2678}},
      {5906, :any, {:objective, 2857}},
      {5908, :any, {:objective, 2853}},
      {5911, :any, {:objective, 2855}},
      {5914, :any, {:objective, 2863}},
      # Lost and Found Department
      {5933, :any, {:objective, 2673}},
      {5935, :any, {:objective, 2920}},
      {5936, :any, {:objective, 2924}},
      {5937, :any, {:objective, 2926}},
      {5940, :any, {:objective, 2921}},
      # The Squirgnasium
      {5873, :any, {:objective, 2670}},
      {5875, :any, {:objective, 2951}},
      {5876, :any, {:objective, 3198}},
      {5878, :any, {:objective, 3199}},
      {5879, :any, {:objective, 2947}},
      # Waste Management Facility
      {5864, :any, {:objective, 2676}},
      {5865, :any, {:objective, 2871}},
      {5867, :any, {:objective, 2868}},
      {5868, :any, {:objective, 2870}},
      {5869, :any, {:objective, 2869}},
      {5870, :any, {:objective, 2873}},
      {6875, :any, {:objective, 2872}},
      # Protostar Petting Zoo
      {5923, :any, {:objective, 2672}},
      {5925, :any, {:objective, 2899}},
      {5926, :any, {:objective, 2927}},
      {5928, :any, {:objective, 2925}},
      {5929, :any, {:objective, 2898}},
      {5930, :any, {:objective, 4524}},
      # H.M.S. Phineas
      {5883, :any, {:objective, 2677}},
      {5885, :any, {:objective, 2922}},
      {5886, :any, {:objective, 2923}},
      {5887, :any, {:objective, 2954}},
      {5888, :any, {:objective, 2955}},
      {5889, :any, {:objective, 2956}},
      {5891, :any, {:objective, 2952}}
    ]
  }

  # Datascape (157), Genetic Archives (159), Initialization Core Y-83 (595), Redmoon Terror (705). A raid's challenge
  # succeeds as its boss falls (`Scripts.Datascape` and the others), so the boss needs no naming.
  @raids %{
    157 => [
      {5770, :any, {:objective, 385}},
      {5774, :any, {:objective, 399}},
      {5780, :any, {:objective, 392}},
      {5781, :any, {:objective, 394}},
      {5795, :any, {:objective, 2503}},
      {5796, :any, {:objective, 2504}},
      {5797, :any, {:objective, 2505}},
      {5799, :any, {:objective, 2507}},
      {5801, :any, {:objective, 2509}},
      {5810, :any, {:objective, 2515}},
      {5813, :any, {:objective, 2518}},
      {5814, :any, {:objective, 2519}},
      {5816, :any, {:objective, 2521}},
      {5817, :any, {:objective, 2522}},
      {5818, :any, {:objective, 2526}},
      {5819, :any, {:objective, 2579}},
      {5820, :any, {:objective, 2580}},
      {5821, :any, {:objective, 2581}},
      {5822, :any, {:objective, 2583}},
      {5823, :any, {:objective, 2584}},
      {5824, :any, {:objective, 2585}},
      {5825, :any, {:objective, 2652}},
      {5827, :any, {:objective, 2651}},
      {5828, :any, {:objective, 2586}},
      {5829, :any, {:objective, 2587}},
      {5830, :any, {:objective, 2588}},
      {5831, :any, {:objective, 2589}}
    ],
    159 => [
      {4742, :any, {:objective, 416}},
      {5017, :any, {:objective, 2702}},
      {5018, :any, {:objective, 2498}},
      {5019, :any, {:objective, 2499}},
      {5020, :any, {:objective, 2500}},
      {5021, :any, {:objective, 2501}},
      {5022, :any, {:objective, 2502}},
      {5047, :any, {:objective, 2572}},
      {5048, :any, {:objective, 2573}},
      {5049, :any, {:objective, 2574}},
      {5050, :any, {:objective, 2575}},
      {5051, :any, {:objective, 2576}},
      {5052, :any, {:objective, 2577}},
      {5077, :any, {:objective, 2604}}
    ],
    595 => [
      {5764, :any, {:objective, 2683}},
      {5765, :any, {:objective, 2684}},
      {5766, :any, {:objective, 4636}}
    ],
    705 => [
      {7057, :any, {:objective, 5348}},
      {7058, :any, {:objective, 5349}},
      {7061, :any, {:objective, 5350}},
      {7062, :any, {:objective, 5351}},
      {7089, :any, {:objective, 5352}},
      {7091, :any, {:objective, 5354}}
    ]
  }

  # The Siege of Tempest Refuge is event 173 for a group of Exiles and 174 for one of Dominion.
  @siege [
    {2834, :normal, {:medal, @bronze}},
    {2833, :normal, {:medal, @silver}},
    {2832, :normal, {:medal, @gold}},
    {4690, :normal, {:run, 20, false}},
    {4691, :normal, {:run, nil, true}},
    {4692, :normal, {:run, 20, true}},
    {2831, :veteran, {:medal, @bronze}},
    {2830, :veteran, {:medal, @silver}},
    {2829, :veteran, {:medal, @gold}},
    {4702, :veteran, {:run, 20, false}},
    {4703, :veteran, {:run, nil, true}},
    {4704, :veteran, {:run, 20, true}}
  ]

  # The adventures: The Malgrave Trail (53), Crimelords of Whitevale (146, its last fights 367-369), War of the Wilds
  # (158), the Siege (173, 174, two of its divisions 65 and 75) and Bay of Betrayal (673). The Hycrest Insurrection's own
  # script awards its achievements (`Scripts.HycrestInsurrection.achievements/3`).
  @adventures %{
    53 => [
      {2755, :normal, {:medal, @bronze}},
      {2756, :normal, {:medal, @silver}},
      {2757, :normal, {:medal, @gold}},
      {4696, :normal, {:run, 55, false}},
      {4697, :normal, {:run, nil, true}},
      {4698, :normal, {:run, 80, true}},
      {2758, :veteran, {:medal, @bronze}},
      {2759, :veteran, {:medal, @silver}},
      {2760, :veteran, {:medal, @gold}},
      {4708, :veteran, {:run, 80, false}},
      {4709, :veteran, {:run, nil, true}},
      {4710, :veteran, {:run, 80, true}}
    ],
    146 => [
      {2783, :normal, {:medal, @bronze}},
      {2784, :normal, {:medal, @silver}},
      {2785, :normal, {:medal, @gold}},
      {4693, :normal, {:run, 45, false}},
      {4694, :normal, {:run, nil, true}},
      {4695, :normal, {:run, 45, true}},
      {2786, :veteran, {:medal, @bronze}},
      {2787, :veteran, {:medal, @silver}},
      {2788, :veteran, {:medal, @gold}},
      {4705, :veteran, {:run, 45, false}},
      {4706, :veteran, {:run, nil, true}},
      {4707, :veteran, {:run, 45, true}}
    ],
    # Loose Ends: Protostar's Overbot, the Marauders' Cap'n Barugh, the Darkspur's Haggar the Hammer
    367 => [{2791, :normal, :complete}],
    368 => [{2790, :normal, :complete}],
    369 => [{2789, :normal, :complete}],
    158 => [
      {4205, :normal, {:medal, @bronze}},
      {4204, :normal, {:medal, @silver}},
      {4203, :normal, {:medal, @gold}},
      {4687, :normal, {:run, 25, false}},
      {4688, :normal, {:run, nil, true}},
      {4689, :normal, {:run, 25, true}},
      {4202, :veteran, {:medal, @bronze}},
      {4201, :veteran, {:medal, @silver}},
      {4200, :veteran, {:medal, @gold}},
      {4699, :veteran, {:run, 25, false}},
      {4700, :veteran, {:run, nil, true}},
      {4701, :veteran, {:run, 25, true}}
    ],
    173 => @siege,
    174 => @siege,
    65 => [{2847, :normal, {:objective, 161}}],
    75 => [{2848, :normal, {:objective, 170}}],
    673 => [
      {5622, :any, {:medal, @bronze}},
      {5623, :any, {:medal, @silver}},
      {5624, :any, {:medal, @gold}},
      {6037, :veteran, {:run, 10, false}},
      {6038, :veteran, {:run, nil, true}},
      {6039, :veteran, {:run, 10, true}}
    ]
  }

  # Infestation (95), Outpost M-13 (108; its other achievement, 1937, is `ScriptedAwards`'), Rage Logic (214, the second
  # of its two events), Space Madness (390), The Gauntlet (446), Deep Space Exploration (447), They Came from Fragment
  # Zero! (680).
  @expeditions %{
    95 => [{6007, :veteran, {:medal, @gold}}],
    108 => [{6006, :veteran, {:medal, @gold}}],
    214 => [{3713, :any, :complete}, {6008, :veteran, {:medal, @gold}}],
    390 => [{3716, :any, :complete}, {6009, :veteran, {:medal, @gold}}],
    446 => [{3718, :any, :complete}, {6011, :veteran, {:medal, @gold}}],
    447 => [{3717, :any, :complete}, {6010, :veteran, {:medal, @gold}}],
    680 => [{6020, :any, :complete}, {6005, :veteran, {:medal, @gold}}]
  }

  @rules @dungeons |> Map.merge(@raids) |> Map.merge(@adventures) |> Map.merge(@expeditions)

  # Ultimate Protogames: "You completed the ... event without anyone in your party dying", by the room's key in
  # `ultimate-protogames.json`. The Waste Management Facility and the Prototentiary have an objective for it (2871, 2857).
  @deathless_rooms %{
    "bev_o_rage" => [5956],
    "slimy_feast" => [5945],
    "hut_hut" => [5966],
    "elemental_hospital" => [5895],
    "lost_and_found" => [5934],
    "squirgnasium" => [5874],
    "petting_zoo" => [5924],
    "hms_phineas" => [5884]
  }

  # The Datascape: "You defeated the elemental pairing of ... and ...", by the pair (`Scripts.Datascape`).
  @elemental_pairs %{
    {:earth, :air} => [5836],
    {:earth, :fire} => [5837],
    {:earth, :logic} => [5838],
    {:water, :air} => [5839],
    {:water, :fire} => [5841],
    {:water, :logic} => [5842],
    {:life, :air} => [5843],
    {:life, :fire} => [5844],
    {:life, :logic} => [5845]
  }

  @doc "Every rule: `%{public event id => [{achievement id, difficulty, condition}]}`."
  @spec rules() :: %{pos_integer() => [rule()]}
  def rules, do: @rules

  @doc "The achievements that objective `objective_id` of public event `event_id` awards as it succeeds, on `difficulty`."
  @spec for_objective(non_neg_integer(), non_neg_integer(), :normal | :veteran) :: [pos_integer()]
  def for_objective(event_id, objective_id, difficulty) do
    for {id, _, {:objective, ^objective_id}} <- rules_for(event_id, difficulty), do: id
  end

  @typedoc """
  How a run ended for a member: their `medal` (0 none), the time the event took, the deaths of everybody who took part,
  the ids of the objectives that succeeded and whether an encounter was defeated.
  """
  @type run :: %{
          medal: non_neg_integer(),
          elapsed_ms: non_neg_integer(),
          deaths: number(),
          succeeded: [non_neg_integer()],
          defeated?: (String.t() -> boolean())
        }

  @doc "The achievements that the success of public event `event_id` on `difficulty` awards a member whose run ended as `run`."
  @spec for_success(non_neg_integer(), :normal | :veteran, run()) :: [pos_integer()]
  def for_success(event_id, difficulty, run) do
    for {id, _, condition} <- rules_for(event_id, difficulty), met?(condition, run), do: id
  end

  @doc "The achievements for winning room `key` of the Ultimate Protogames with nobody dying in it."
  @spec for_deathless_room(String.t()) :: [pos_integer()]
  def for_deathless_room(key), do: Map.get(@deathless_rooms, key, [])

  @doc "The achievements for defeating the Datascape's elemental pair `{fixed, floating}`."
  @spec for_elemental_pair({atom(), atom()}) :: [pos_integer()]
  def for_elemental_pair(pair), do: Map.get(@elemental_pairs, pair, [])

  @doc "Every achievement id a rule here awards."
  @spec achievement_ids() :: [pos_integer()]
  def achievement_ids do
    ruled = for {_event, rules} <- @rules, {id, _, _} <- rules, do: id
    Enum.uniq(ruled ++ List.flatten(Map.values(@deathless_rooms) ++ Map.values(@elemental_pairs)))
  end

  defp rules_for(event_id, difficulty),
    do:
      @rules |> Map.get(event_id, []) |> Enum.filter(fn {_, d, _} -> d in [:any, difficulty] end)

  defp met?(:complete, _run), do: true
  defp met?({:medal, tier}, run), do: run.medal >= tier

  defp met?({:run, minutes, deathless?}, run) do
    (minutes == nil or run.elapsed_ms < minutes * 60_000) and (not deathless? or run.deaths == 0)
  end

  defp met?({:objective, id, encounter}, run),
    do: id in run.succeeded and run.defeated?.(encounter)

  # (awarded as it succeeded: `for_objective/3`)
  defp met?({:objective, _id}, _run), do: false
end
