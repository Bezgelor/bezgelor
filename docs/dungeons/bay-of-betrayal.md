# Bay of Betrayal

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/bay-of-betrayal.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [DD] | http://web.archive.org/web/20150419092519/http://www.wildstar-online.com/en/news/2015-04-16-deep-dive-bay-of-betrayal | Official Deep Dive (2015-04-16): premise, Technopathy, rewards |
| [QT] | http://web.archive.org/web/20150523023631/http://queuetimes.com/wildstar-bay-betrayal-walkthrough/ | PTR walkthrough: rooms, minibosses, Calidor |
| [JH] | http://web.archive.org/web/20160411151629/http://www.jabbithole.com/public-events/levian-bay-adventure-673, `trial-of-cunning-675`, `charging-station-695`, `npcs/calidor-antevian-352-veteran` | Objectives, NPCs |

Videos: official stream https://www.youtube.com/watch?v=thvJIdSsk8g; PTR run to the
last boss https://www.youtube.com/watch?v=fdcIP4kJn9M.

## Overview

**Client identity (derived):**

- World.tbl row 3176: asset `Map\AdventureLevianBay`, name "", type 6, flags 20, primeLevelMax 0, veteranTierScalingType 0, rewardRotationContentId 0.
- Chunk bounds [890, 815, 977, 883] (32-unit cells, origin cell 1024), so the playable box is roughly x -4288..-1504, z -6688..-4512 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 1336 `.area` files under `Map/AdventureLevianBay/`; the ones with real geometry (>20 KB) are: 0000 (182 KB), 0001 (705 KB), 0100 (705 KB), 0101 (1160 KB), 0102 (429 KB), 0201 (429 KB), 1b38 (95 KB), 1b39 (25 KB), 1c37 (95 KB), 1c38 (1338 KB), 1c39 (827 KB), 1c3a (27 KB), 1d37 (25 KB), 1d38 (827 KB), 1d39 (1160 KB), 1d3a (429 KB), 1e38 (27 KB), 1e39 (429 KB), 243a (45 KB), 243b (45 KB), 243c (45 KB), 243d (45 KB), 243e (45 KB), 243f (35 KB), 2440 (41 KB), 2441 (37 KB), 2442 (37 KB), 2443 (36 KB), 2444 (45 KB), 2445 (71 KB), 2446 (95 KB), 2447 (95 KB), 2448 (95 KB), 2449 (95 KB), 244a (95 KB), 244b (95 KB), 244c (95 KB), 244d (95 KB), 244e (95 KB), 244f (95 KB), 2450 (95 KB), 2451 (95 KB), 2452 (95 KB), 2453 (95 KB), 2454 (95 KB), 2455 (95 KB), 2456 (95 KB), 2457 (25 KB), 2539 (50 KB), 253a (349 KB), 253b (291 KB), 253c (264 KB), 253d (282 KB), 253e (259 KB), 253f (300 KB), 2540 (273 KB), 2541 (264 KB), 2542 (277 KB), 2543 (268 KB), 2544 (282 KB), 2545 (340 KB), 2546 (1135 KB), 2547 (1338 KB), 2548 (1338 KB), 2549 (1338 KB), 254a (1338 KB), 254b (1338 KB), 254c (1338 KB), 254d (1338 KB), 254e (1338 KB), 254f (1338 KB), 2550 (1338 KB), 2551 (1338 KB), 2552 (1338 KB), 2553 (1338 KB), 2554 (1338 KB), 2555 (1338 KB), 2556 (1338 KB), 2557 (827 KB), 2558 (27 KB), 2639 (45 KB), 263a (309 KB), 263b (182 KB), 263c (182 KB), 263d (182 KB), 263e (182 KB), 263f (182 KB), 2640 (182 KB), 2641 (182 KB), 2642 (182 KB), 2643 (182 KB), 2644 (182 KB), 2645 (182 KB), 2646 (309 KB), 2647 (480 KB), 2648 (480 KB), 2649 (480 KB), 264a (480 KB), 264b (480 KB), 264c (480 KB), 264d (480 KB), 264e (480 KB), 264f (480 KB), 2650 (480 KB), 2651 (480 KB), 2652 (480 KB), 2653 (480 KB), 2654 (480 KB), 2655 (480 KB), 2656 (480 KB), 2657 (1180 KB), 2658 (429 KB), 2739 (53 KB), 273a (426 KB), 273b (295 KB), 273c (327 KB), 273d (200 KB), 273e (182 KB), 273f (182 KB), 2740 (182 KB), 2741 (182 KB), 2742 (182 KB), 2743 (182 KB), 2744 (182 KB), 2745 (182 KB), 2746 (182 KB), 2747 (182 KB), 2748 (182 KB), 2749 (182 KB), 274a (182 KB), 274b (182 KB), 274c (182 KB), 274d (182 KB), 274e (182 KB), 274f (182 KB), 2750 (182 KB), 2751 (187 KB), 2752 (1220 KB), 2753 (1203 KB), 2754 (1203 KB), 2755 (1203 KB), 2756 (1203 KB), 2757 (1183 KB), 2758 (484 KB), 2759 (95 KB), 275a (95 KB), 275b (25 KB), 283a (45 KB), 283b (54 KB), 283c (172 KB), 283d (200 KB), 283e (182 KB), 283f (182 KB), 2840 (182 KB), 2841 (182 KB), 2842 (182 KB), 2843 (182 KB), 2844 (182 KB), 2845 (182 KB), 2846 (182 KB), 2847 (182 KB), 2848 (182 KB), 2849 (182 KB), 284a (182 KB), 284b (182 KB), 284c (182 KB), 284d (182 KB), 284e (182 KB), 284f (182 KB), 2850 (182 KB), 2851 (187 KB), 2852 (864 KB), 2853 (1338 KB), 2854 (1338 KB), 2855 (1338 KB), 2856 (1338 KB), 2857 (1338 KB), 2858 (1338 KB), 2859 (1338 KB), 285a (1338 KB), 285b (827 KB), 285c (27 KB), 293c (125 KB), 293d (182 KB), 293e (182 KB), 293f (182 KB), 2940 (182 KB), 2941 (182 KB), 2942 (182 KB), 2943 (182 KB), 2944 (182 KB), 2945 (182 KB), 2946 (182 KB), 2947 (182 KB), 2948 (182 KB), 2949 (182 KB), 294a (182 KB), 294b (182 KB), 294c (182 KB), 294d (182 KB), 294e (182 KB), 294f (182 KB), 2950 (182 KB), 2951 (182 KB), 2952 (187 KB), 2953 (480 KB), 2954 (480 KB), 2955 (480 KB), 2956 (480 KB), 2957 (480 KB), 2958 (480 KB), 2959 (480 KB), 295a (480 KB), 295b (1180 KB), 295c (429 KB), 2a3c (139 KB), 2a3d (182 KB), 2a3e (182 KB), 2a3f (182 KB), 2a40 (182 KB), 2a41 (182 KB), 2a42 (182 KB), 2a43 (182 KB), 2a44 (182 KB), 2a45 (182 KB), 2a46 (182 KB), 2a47 (182 KB), 2a48 (182 KB), 2a49 (182 KB), 2a4a (182 KB), 2a4b (182 KB), 2a4c (182 KB), 2a4d (182 KB), 2a4e (182 KB), 2a4f (182 KB), 2a50 (182 KB), 2a51 (182 KB), 2a52 (182 KB), 2a53 (182 KB), 2a54 (182 KB), 2a55 (182 KB), 2a56 (182 KB), 2a57 (182 KB), 2a58 (182 KB), 2a59 (182 KB), 2a5a (182 KB), 2a5b (1180 KB), 2a5c (429 KB), 2b3c (124 KB), 2b3d (182 KB), 2b3e (182 KB), 2b3f (182 KB), 2b40 (182 KB), 2b41 (182 KB), 2b42 (182 KB), 2b43 (182 KB), 2b44 (182 KB), 2b45 (182 KB), 2b46 (182 KB), 2b47 (182 KB), 2b48 (182 KB), 2b49 (182 KB), 2b4a (182 KB), 2b4b (182 KB), 2b4c (182 KB), 2b4d (182 KB), 2b4e (182 KB), 2b4f (182 KB), 2b50 (182 KB), 2b51 (182 KB), 2b52 (182 KB), 2b53 (182 KB), 2b54 (182 KB), 2b55 (182 KB), 2b56 (182 KB), 2b57 (182 KB), 2b58 (182 KB), 2b59 (182 KB), 2b5a (182 KB), 2b5b (1180 KB), 2b5c (429 KB), 2c3c (156 KB), 2c3d (182 KB), 2c3e (182 KB), 2c3f (182 KB), 2c40 (182 KB), 2c41 (182 KB), 2c42 (182 KB), 2c43 (182 KB), 2c44 (182 KB), 2c45 (182 KB), 2c46 (182 KB), 2c47 (182 KB), 2c48 (182 KB), 2c49 (182 KB), 2c4a (182 KB), 2c4b (182 KB), 2c4c (182 KB), 2c4d (182 KB), 2c4e (182 KB), 2c4f (182 KB), 2c50 (182 KB), 2c51 (182 KB), 2c52 (182 KB), 2c53 (182 KB), 2c54 (182 KB), 2c55 (182 KB), 2c56 (182 KB), 2c57 (182 KB), 2c58 (182 KB), 2c59 (182 KB), 2c5a (182 KB), 2c5b (1180 KB), 2c5c (429 KB), 2d3c (133 KB), 2d3d (182 KB), 2d3e (182 KB), 2d3f (182 KB), 2d40 (182 KB), 2d41 (182 KB), 2d42 (182 KB), 2d43 (182 KB), 2d44 (182 KB), 2d45 (182 KB), 2d46 (182 KB), 2d47 (182 KB), 2d48 (182 KB), 2d49 (182 KB), 2d4a (182 KB), 2d4b (182 KB), 2d4c (182 KB), 2d4d (182 KB), 2d4e (182 KB), 2d4f (182 KB), 2d50 (182 KB), 2d51 (182 KB), 2d52 (182 KB), 2d53 (182 KB), 2d54 (182 KB), 2d55 (182 KB), 2d56 (182 KB), 2d57 (182 KB), 2d58 (182 KB), 2d59 (182 KB), 2d5a (182 KB), 2d5b (1180 KB), 2d5c (429 KB), 2e3c (156 KB), 2e3d (309 KB), 2e3e (327 KB), 2e3f (322 KB), 2e40 (295 KB), 2e41 (182 KB), 2e42 (182 KB), 2e43 (182 KB), 2e44 (182 KB), 2e45 (182 KB), 2e46 (182 KB), 2e47 (182 KB), 2e48 (182 KB), 2e49 (182 KB), 2e4a (182 KB), 2e4b (182 KB), 2e4c (182 KB), 2e4d (182 KB), 2e4e (182 KB), 2e4f (182 KB), 2e50 (182 KB), 2e51 (182 KB), 2e52 (182 KB), 2e53 (182 KB), 2e54 (182 KB), 2e55 (182 KB), 2e56 (182 KB), 2e57 (182 KB), 2e58 (182 KB), 2e59 (182 KB), 2e5a (182 KB), 2e5b (1180 KB), 2e5c (429 KB), 2f37 (309 KB), 2f38 (327 KB), 2f39 (129 KB), 2f3a (156 KB), 2f3b (144 KB), 2f3c (107 KB), 2f3d (36 KB), 2f3f (21 KB), 2f40 (57 KB), 2f41 (172 KB), 2f42 (172 KB), 2f43 (172 KB), 2f44 (172 KB), 2f45 (172 KB), 2f46 (172 KB), 2f47 (172 KB), 2f48 (172 KB), 2f49 (172 KB), 2f4a (245 KB), 2f4b (182 KB), 2f4c (182 KB), 2f4d (182 KB), 2f4e (182 KB), 2f4f (182 KB), 2f50 (182 KB), 2f51 (182 KB), 2f52 (182 KB), 2f53 (182 KB), 2f54 (182 KB), 2f55 (182 KB), 2f56 (182 KB), 2f57 (182 KB), 2f58 (182 KB), 2f59 (182 KB), 2f5a (182 KB), 2f5b (1180 KB), 2f5c (429 KB), 3037 (569 KB), 3038 (607 KB), 3039 (705 KB), 303a (780 KB), 303b (649 KB), 303c (628 KB), 303d (518 KB), 304a (99 KB), 304b (182 KB), 304c (182 KB), 304d (182 KB), 304e (182 KB), 304f (182 KB), 3050 (182 KB), 3051 (182 KB), 3052 (182 KB), 3053 (182 KB), 3054 (182 KB), 3055 (182 KB), 3056 (182 KB), 3057 (182 KB), 3058 (182 KB), 3059 (182 KB), 305a (182 KB), 305b (1180 KB), 305c (429 KB), 3135 (262 KB), 3136 (590 KB), 3137 (617 KB), 3138 (747 KB), 3139 (1584 KB), 313a (2422 KB), 313b (2133 KB), 313c (2218 KB), 313d (1339 KB), 313e (121 KB), 313f (303 KB), 3140 (267 KB), 3141 (453 KB), 3142 (456 KB), 3143 (506 KB), 3144 (542 KB), 3145 (403 KB), 3146 (262 KB), 314a (100 KB), 314b (182 KB), 314c (182 KB), 314d (182 KB), 314e (182 KB), 314f (182 KB), 3150 (182 KB), 3151 (182 KB), 3152 (182 KB), 3153 (182 KB), 3154 (182 KB), 3155 (182 KB), 3156 (182 KB), 3157 (182 KB), 3158 (182 KB), 3159 (182 KB), 315a (182 KB), 315b (1180 KB), 315c (429 KB), 3232 (20 KB), 3233 (302 KB), 3234 (257 KB), 3235 (559 KB), 3236 (793 KB), 3237 (2313 KB), 3238 (3185 KB), 3239 (3436 KB), 323a (3639 KB), 323b (3192 KB), 323c (3115 KB), 323d (2667 KB), 323e (1312 KB), 323f (1085 KB), 3240 (2327 KB), 3241 (2739 KB), 3242 (2987 KB), 3243 (2909 KB), 3244 (2888 KB), 3245 (2417 KB), 3246 (2203 KB), 3247 (80 KB), 3248 (25 KB), 3249 (25 KB), 324a (45 KB), 324b (172 KB), 324c (172 KB), 324d (246 KB), 324e (182 KB), 324f (182 KB), 3250 (182 KB), 3251 (182 KB), 3252 (182 KB), 3253 (182 KB), 3254 (182 KB), 3255 (182 KB), 3256 (182 KB), 3257 (182 KB), 3258 (182 KB), 3259 (182 KB), 325a (182 KB), 325b (1180 KB), 325c (429 KB), 3332 (296 KB), 3333 (218 KB), 3334 (200 KB), 3335 (591 KB), 3336 (1050 KB), 3337 (3572 KB), 3338 (4604 KB), 3339 (4777 KB), 333a (3921 KB), 333b (3480 KB), 333c (3249 KB), 333d (3330 KB), 333e (3146 KB), 333f (2828 KB), 3340 (3229 KB), 3341 (3452 KB), 3342 (3635 KB), 3343 (3857 KB), 3344 (3785 KB), 3345 (3724 KB), 3346 (2433 KB), 3347 (521 KB), 3348 (380 KB), 3349 (75 KB), 334a (24 KB), 334d (100 KB), 334e (182 KB), 334f (182 KB), 3350 (182 KB), 3351 (182 KB), 3352 (182 KB), 3353 (182 KB), 3354 (182 KB), 3355 (182 KB), 3356 (182 KB), 3357 (182 KB), 3358 (182 KB), 3359 (182 KB), 335a (182 KB), 335b (1180 KB), 335c (429 KB), 3432 (266 KB), 3433 (182 KB), 3434 (191 KB), 3435 (434 KB), 3436 (426 KB), 3437 (2903 KB), 3438 (4315 KB), 3439 (4593 KB), 343a (3829 KB), 343b (3563 KB), 343c (3059 KB), 343d (2748 KB), 343e (3212 KB), 343f (3575 KB), 3440 (3203 KB), 3441 (2786 KB), 3442 (2920 KB), 3443 (2930 KB), 3444 (2954 KB), 3445 (3605 KB), 3446 (3395 KB), 3447 (2697 KB), 3448 (2700 KB), 3449 (1999 KB), 344a (56 KB), 344d (100 KB), 344e (182 KB), 344f (182 KB), 3450 (182 KB), 3451 (182 KB), 3452 (182 KB), 3453 (182 KB), 3454 (182 KB), 3455 (182 KB), 3456 (182 KB), 3457 (182 KB), 3458 (182 KB), 3459 (182 KB), 345a (182 KB), 345b (1180 KB), 345c (429 KB), 3532 (252 KB), 3533 (182 KB), 3534 (182 KB), 3535 (421 KB), 3536 (458 KB), 3537 (2746 KB), 3538 (3737 KB), 3539 (4421 KB), 353a (4021 KB), 353b (3670 KB), 353c (2906 KB), 353d (2479 KB), 353e (2621 KB), 353f (2650 KB), 3540 (2896 KB), 3541 (3120 KB), 3542 (2773 KB), 3543 (2887 KB), 3544 (3479 KB), 3545 (4226 KB), 3546 (3831 KB), 3547 (4215 KB), 3548 (3552 KB), 3549 (3078 KB), 354a (397 KB), 354d (100 KB), 354e (182 KB), 354f (182 KB), 3550 (182 KB), 3551 (182 KB), 3552 (182 KB), 3553 (182 KB), 3554 (182 KB), 3555 (182 KB), 3556 (182 KB), 3557 (182 KB), 3558 (182 KB), 3559 (182 KB), 355a (182 KB), 355b (1180 KB), 355c (429 KB), 3632 (247 KB), 3633 (182 KB), 3634 (236 KB), 3635 (596 KB), 3636 (788 KB), 3637 (2425 KB), 3638 (3567 KB), 3639 (4141 KB), 363a (4636 KB), 363b (3931 KB), 363c (2728 KB), 363d (2740 KB), 363e (3017 KB), 363f (3169 KB), 3640 (3470 KB), 3641 (2900 KB), 3642 (2512 KB), 3643 (2778 KB), 3644 (4104 KB), 3645 (4374 KB), 3646 (3367 KB), 3647 (3725 KB), 3648 (4087 KB), 3649 (2716 KB), 364a (377 KB), 364d (100 KB), 364e (182 KB), 364f (182 KB), 3650 (182 KB), 3651 (182 KB), 3652 (182 KB), 3653 (182 KB), 3654 (182 KB), 3655 (182 KB), 3656 (182 KB), 3657 (182 KB), 3658 (182 KB), 3659 (182 KB), 365a (182 KB), 365b (1180 KB), 365c (429 KB), 3732 (273 KB), 3733 (570 KB), 3734 (828 KB), 3735 (1300 KB), 3736 (1378 KB), 3737 (2723 KB), 3738 (3902 KB), 3739 (3672 KB), 373a (3664 KB), 373b (3657 KB), 373c (3603 KB), 373d (3451 KB), 373e (3381 KB), 373f (3361 KB), 3740 (2771 KB), 3741 (3948 KB), 3742 (5210 KB), 3743 (4342 KB), 3744 (4733 KB), 3745 (4495 KB), 3746 (3955 KB), 3747 (4550 KB), 3748 (3696 KB), 3749 (2676 KB), 374a (444 KB), 374d (100 KB), 374e (182 KB), 374f (182 KB), 3750 (182 KB), 3751 (182 KB), 3752 (182 KB), 3753 (182 KB), 3754 (182 KB), 3755 (182 KB), 3756 (182 KB), 3757 (182 KB), 3758 (182 KB), 3759 (182 KB), 375a (182 KB), 375b (1180 KB), 375c (429 KB), 3832 (525 KB), 3833 (422 KB), 3834 (488 KB), 3835 (464 KB), 3836 (1672 KB), 3837 (3093 KB), 3838 (3919 KB), 3839 (4205 KB), 383a (4925 KB), 383b (4546 KB), 383c (4284 KB), 383d (4253 KB), 383e (3431 KB), 383f (3321 KB), 3840 (3173 KB), 3841 (4201 KB), 3842 (4390 KB), 3843 (3549 KB), 3844 (3112 KB), 3845 (4178 KB), 3846 (3609 KB), 3847 (3605 KB), 3848 (3558 KB), 3849 (3303 KB), 384a (540 KB), 384d (100 KB), 384e (182 KB), 384f (182 KB), 3850 (182 KB), 3851 (182 KB), 3852 (182 KB), 3853 (182 KB), 3854 (182 KB), 3855 (182 KB), 3856 (182 KB), 3857 (182 KB), 3858 (182 KB), 3859 (182 KB), 385a (182 KB), 385b (1180 KB), 385c (429 KB), 3932 (449 KB), 3933 (820 KB), 3934 (1497 KB), 3935 (2606 KB), 3936 (3670 KB), 3937 (3643 KB), 3938 (3944 KB), 3939 (5257 KB), 393a (5247 KB), 393b (5122 KB), 393c (4252 KB), 393d (3842 KB), 393e (3355 KB), 393f (3183 KB), 3940 (3454 KB), 3941 (3191 KB), 3942 (4213 KB), 3943 (3584 KB), 3944 (4731 KB), 3945 (3939 KB), 3946 (2314 KB), 3947 (2947 KB), 3948 (3665 KB), 3949 (3463 KB), 394a (542 KB), 394d (100 KB), 394e (182 KB), 394f (182 KB), 3950 (182 KB), 3951 (182 KB), 3952 (182 KB), 3953 (182 KB), 3954 (182 KB), 3955 (182 KB), 3956 (182 KB), 3957 (182 KB), 3958 (182 KB), 3959 (182 KB), 395a (182 KB), 395b (1180 KB), 395c (429 KB), 3a31 (105 KB), 3a32 (977 KB), 3a33 (2091 KB), 3a34 (3444 KB), 3a35 (3789 KB), 3a36 (3547 KB), 3a37 (3764 KB), 3a38 (3614 KB), 3a39 (4200 KB), 3a3a (4611 KB), 3a3b (4303 KB), 3a3c (3590 KB), 3a3d (3350 KB), 3a3e (3146 KB), 3a3f (3147 KB), 3a40 (3295 KB), 3a41 (2659 KB), 3a42 (4344 KB), 3a43 (5166 KB), 3a44 (5049 KB), 3a45 (3975 KB), 3a46 (3423 KB), 3a47 (3442 KB), 3a48 (3551 KB), 3a49 (2859 KB), 3a4a (547 KB), 3a4d (100 KB), 3a4e (182 KB), 3a4f (182 KB), 3a50 (182 KB), 3a51 (182 KB), 3a52 (182 KB), 3a53 (182 KB), 3a54 (182 KB), 3a55 (182 KB), 3a56 (182 KB), 3a57 (182 KB), 3a58 (182 KB), 3a59 (182 KB), 3a5a (182 KB), 3a5b (1180 KB), 3a5c (429 KB), 3b30 (215 KB), 3b31 (807 KB), 3b32 (1793 KB), 3b33 (2940 KB), 3b34 (3648 KB), 3b35 (3476 KB), 3b36 (3493 KB), 3b37 (4230 KB), 3b38 (3445 KB), 3b39 (3431 KB), 3b3a (3557 KB), 3b3b (3656 KB), 3b3c (4001 KB), 3b3d (3744 KB), 3b3e (3638 KB), 3b3f (3275 KB), 3b40 (3412 KB), 3b41 (3203 KB), 3b42 (4105 KB), 3b43 (3811 KB), 3b44 (4397 KB), 3b45 (3316 KB), 3b46 (2913 KB), 3b47 (3660 KB), 3b48 (3417 KB), 3b49 (2626 KB), 3b4a (551 KB), 3b4d (100 KB), 3b4e (182 KB), 3b4f (182 KB), 3b50 (182 KB), 3b51 (182 KB), 3b52 (182 KB), 3b53 (239 KB), 3b54 (321 KB), 3b55 (316 KB), 3b56 (326 KB), 3b57 (315 KB), 3b58 (216 KB), 3b59 (182 KB), 3b5a (182 KB), 3b5b (1180 KB), 3b5c (429 KB), 3c2e (38 KB), 3c2f (1175 KB), 3c30 (2263 KB), 3c31 (2693 KB), 3c32 (2935 KB), 3c33 (3999 KB), 3c34 (3726 KB), 3c35 (4096 KB), 3c36 (4476 KB), 3c37 (4551 KB), 3c38 (3465 KB), 3c39 (3395 KB), 3c3a (3509 KB), 3c3b (4018 KB), 3c3c (3781 KB), 3c3d (4079 KB), 3c3e (3698 KB), 3c3f (3539 KB), 3c40 (3613 KB), 3c41 (3732 KB), 3c42 (4094 KB), 3c43 (3509 KB), 3c44 (4584 KB), 3c45 (3384 KB), 3c46 (3989 KB), 3c47 (3806 KB), 3c48 (3009 KB), 3c49 (2249 KB), 3c4a (569 KB), 3c4d (97 KB), 3c4e (314 KB), 3c4f (319 KB), 3c50 (326 KB), 3c51 (330 KB), 3c52 (318 KB), 3c53 (424 KB), 3c58 (488 KB), 3c59 (1176 KB), 3c5a (1180 KB), 3c5b (1160 KB), 3c5c (429 KB), 3d2e (541 KB), 3d2f (2114 KB), 3d30 (3810 KB), 3d31 (4207 KB), 3d32 (3945 KB), 3d33 (4030 KB), 3d34 (3912 KB), 3d35 (4352 KB), 3d36 (4852 KB), 3d37 (4993 KB), 3d38 (3348 KB), 3d39 (3885 KB), 3d3a (3524 KB), 3d3b (3805 KB), 3d3c (3503 KB), 3d3d (3779 KB), 3d3e (3946 KB), 3d3f (4413 KB), 3d40 (3878 KB), 3d41 (3177 KB), 3d42 (3093 KB), 3d43 (3814 KB), 3d44 (3763 KB), 3d45 (3048 KB), 3d46 (3197 KB), 3d47 (3206 KB), 3d48 (2228 KB), 3d49 (605 KB), 3d4a (546 KB), 3d59 (407 KB), 3d5a (429 KB), 3d5b (429 KB), 3e2e (689 KB), 3e2f (2948 KB), 3e30 (3448 KB), 3e31 (4141 KB), 3e32 (4255 KB), 3e33 (3692 KB), 3e34 (3977 KB), 3e35 (5310 KB), 3e36 (5659 KB), 3e37 (4029 KB), 3e38 (3929 KB), 3e39 (4599 KB), 3e3a (3938 KB), 3e3b (3417 KB), 3e3c (3824 KB), 3e3d (3687 KB), 3e3e (3683 KB), 3e3f (4067 KB), 3e40 (3897 KB), 3e41 (3773 KB), 3e42 (3169 KB), 3e43 (3788 KB), 3e44 (2972 KB), 3e45 (2813 KB), 3e46 (2799 KB), 3e47 (1789 KB), 3e48 (532 KB), 3e49 (473 KB), 3e4a (80 KB), 3f2e (798 KB), 3f2f (3546 KB), 3f30 (3991 KB), 3f31 (4305 KB), 3f32 (4094 KB), 3f33 (3697 KB), 3f34 (4002 KB), 3f35 (4935 KB), 3f36 (4754 KB), 3f37 (4352 KB), 3f38 (3443 KB), 3f39 (4176 KB), 3f3a (3763 KB), 3f3b (4096 KB), 3f3c (4157 KB), 3f3d (3664 KB), 3f3e (3490 KB), 3f3f (3170 KB), 3f40 (3635 KB), 3f41 (3698 KB), 3f42 (2901 KB), 3f43 (2861 KB), 3f44 (2397 KB), 3f45 (2286 KB), 3f46 (2501 KB), 3f47 (1071 KB), 3f48 (249 KB), 3f49 (41 KB), 402e (370 KB), 402f (2344 KB), 4030 (3685 KB), 4031 (3792 KB), 4032 (3267 KB), 4033 (2669 KB), 4034 (4167 KB), 4035 (4149 KB), 4036 (5001 KB), 4037 (4122 KB), 4038 (3302 KB), 4039 (3730 KB), 403a (3991 KB), 403b (3866 KB), 403c (4136 KB), 403d (3457 KB), 403e (3793 KB), 403f (4013 KB), 4040 (3497 KB), 4041 (3035 KB), 4042 (2805 KB), 4043 (2131 KB), 4044 (910 KB), 4045 (981 KB), 4046 (917 KB), 4047 (709 KB), 4048 (113 KB), 412f (794 KB), 4130 (1866 KB), 4131 (2907 KB), 4132 (2441 KB), 4133 (2339 KB), 4134 (3741 KB), 4135 (4059 KB), 4136 (3931 KB), 4137 (3995 KB), 4138 (3577 KB), 4139 (3669 KB), 413a (3361 KB), 413b (3255 KB), 413c (3278 KB), 413d (3307 KB), 413e (4406 KB), 413f (4295 KB), 4140 (3120 KB), 4141 (2781 KB), 4142 (1705 KB), 4143 (1645 KB), 4144 (1362 KB), 4145 (834 KB), 4146 (589 KB), 4147 (77 KB), 422f (285 KB), 4230 (860 KB), 4231 (1920 KB), 4232 (2241 KB), 4233 (2238 KB), 4234 (2863 KB), 4235 (3666 KB), 4236 (3129 KB), 4237 (3042 KB), 4238 (3631 KB), 4239 (3527 KB), 423a (3116 KB), 423b (3178 KB), 423c (3399 KB), 423d (4573 KB), 423e (3045 KB), 423f (2880 KB), 4240 (2984 KB), 4241 (2675 KB), 4242 (1592 KB), 4243 (1141 KB), 4244 (750 KB), 432f (93 KB), 4330 (428 KB), 4331 (613 KB), 4332 (647 KB), 4333 (780 KB), 4334 (1112 KB), 4335 (1990 KB), 4336 (2504 KB), 4337 (3683 KB), 4338 (3479 KB), 4339 (3396 KB), 433a (3374 KB), 433b (2958 KB), 433c (2593 KB), 433d (2504 KB), 433e (2223 KB), 433f (2554 KB), 4340 (2700 KB), 4341 (2440 KB), 4342 (892 KB), 4343 (238 KB), 4344 (60 KB), 4346 (35 KB), 4347 (22 KB), 4434 (334 KB), 4435 (1021 KB), 4436 (2174 KB), 4437 (3677 KB), 4438 (3094 KB), 4439 (3672 KB), 443a (3627 KB), 443b (2611 KB), 443c (2064 KB), 443d (3116 KB), 443e (2406 KB), 443f (2311 KB), 4440 (1651 KB), 4441 (1632 KB), 4442 (800 KB), 4443 (27 KB), 4534 (326 KB), 4535 (587 KB), 4536 (1184 KB), 4537 (3054 KB), 4538 (3067 KB), 4539 (3994 KB), 453a (3377 KB), 453b (2933 KB), 453c (2863 KB), 453d (3275 KB), 453e (3159 KB), 453f (2609 KB), 4540 (1622 KB), 4541 (1504 KB), 4542 (512 KB), 4543 (33 KB), 4544 (177 KB), 4545 (64 KB), 4546 (61 KB), 4634 (321 KB), 4635 (587 KB), 4636 (897 KB), 4637 (2641 KB), 4638 (2981 KB), 4639 (2236 KB), 463a (3049 KB), 463b (2100 KB), 463c (2383 KB), 463d (2036 KB), 463e (1636 KB), 463f (1905 KB), 4640 (1540 KB), 4641 (739 KB), 4642 (387 KB), 4643 (29 KB), 4644 (119 KB), 4645 (32 KB), 4646 (33 KB), 4734 (20 KB), 4735 (417 KB), 4736 (685 KB), 4737 (1591 KB), 4738 (1547 KB), 4739 (1040 KB), 473a (1095 KB), 473b (1103 KB), 473c (1065 KB), 473d (1387 KB), 473e (1083 KB), 473f (1060 KB), 4740 (1023 KB), 4741 (619 KB), 4742 (109 KB), 4743 (27 KB), 4835 (45 KB), 4836 (783 KB), 4837 (1116 KB), 4838 (754 KB), 4839 (568 KB), 483a (444 KB), 483b (760 KB), 483c (647 KB), 483d (1229 KB), 483e (467 KB), 483f (626 KB), 4840 (592 KB), 4841 (554 KB), 4936 (489 KB), 4937 (718 KB), 4938 (140 KB), 4939 (193 KB), 493a (125 KB), 493b (26 KB), 493c (481 KB), 493d (760 KB), 493e (118 KB), 493f (191 KB), 4940 (63 KB), 4944 (20 KB), 4a36 (336 KB), 4a37 (553 KB), 4a39 (32 KB), 4a3b (23 KB), 4a3c (38 KB), 4a3d (60 KB), 4a3e (24 KB), 4a3f (35 KB), 4a40 (28 KB), 4a41 (20 KB), 4a44 (20 KB), 0307 (25 KB), 0407 (194 KB), 0408 (239 KB), 0409 (239 KB), 040a (226 KB), 0507 (230 KB), 0508 (513 KB), 0509 (536 KB), 050a (547 KB), 050b (239 KB), 0606 (312 KB), 0607 (446 KB), 0608 (370 KB), 0609 (269 KB), 060a (547 KB), 060b (239 KB), 0705 (47 KB), 0706 (491 KB), 0707 (547 KB), 0708 (532 KB), 0709 (192 KB), 070a (310 KB), 070b (134 KB), 0806 (303 KB), 0807 (532 KB), 0808 (183 KB), 0907 (34 KB), 0908 (72 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 3030 "Olyssia"; 4593 "Levian Bay"; 4595 "Seaspine Forest" (parent 4593); 4597 "Stalker's Den" (parent 4595); 4598 "Seaspine Cove" (parent 4595); 4599 "Jagged Cove" (parent 4595); 4600 "Stormcaller Landing" (parent 4595); 4601 "Star-Comm Station" (parent 4593); 4603 "The Elder Vault" (parent 4602); 4604 "The Elder Vault" (parent 4602); 4607 "The Elder Vault" (parent 4602); 4610 "Seaspine Point" (parent 4601); 4614 "Alain's Refuge" (parent 4593); 4638 "Sublevel Theta" (parent 4609); 4639 "Sublevel Theta" (parent 4609); 4640 "Sublevel Theta" (parent 4609); 4641 "Security Hub Sigma" (parent 4608); 4642 "Security Hub Sigma" (parent 4608); 4643 "Security Hub Sigma" (parent 4608).
- MatchingGameMap 86: "Veteran: Bay of Betrayal", game type 44 "Veteran Adventures - 50+" (team 5, level 50-50), recommended item level 60, achievement category 330.

- You are a technopath sent by Avra Darkos (Exile) or Axis Pheydra (Dominion) to
  Levian Bay, posing as an acolyte competing to reach Calidor Antevian first; the
  instance-only **Technopathy** ability siphons energy from power sources and uses
  it on Eldan tech and augmented creatures (reference, [DD]).
- Released with Drop 5, Invasion: Nexus (reference, [DD]). The client only queues
  "Veteran: Bay of Betrayal" (derived, MatchingGameMap 86); creatures are tier 3,
  level 50 (derived).
- Entrance: Star-Comm Basin (reference,
  https://wildstaronline-archive.fandom.com/wiki/Adventure); no capture exists, so
  the JSON entrance is a placeholder. Entry quest "Troubleshoot Sim Core L-86"
  (reference, http://web.archive.org/web/20160409025215/http://www.jabbithole.com/zones/bay-of-betrayal-307).

## Layout and progression

Main event 673 "Levian Bay Adventure" (type 18 AdventureLevianBay) (derived):
Survive the Trials; Quickly Engage Your Competition (45 s); Kill Your Competition;
Complete the Trials of Will, Cunning and Endurance; Stop your Competitors (240 s);
Meet (38 s), Confront and Kill Calidor Antevian (derived objectives 4358-4715).

1. **Intro** (E672 "The Truth Will Set You Free"): talk to Herald Anku'mar (68376),
   listen to his speech, protect him (derived).
2. **Trial of Will** (E674): race to the Malverine cave (Grimvault nursery
   creatures, derived), speak to the Stalker, defeat 3 waves of augmented Malverine
   (derived).
3. **Trial of Cunning** (E675): locate the augmented canimids, gain control of
   Varmintron (68206) and Gopherzoid (68207), use the canimid tunnel into Star-Comm
   Station (derived). Burn both down, drain the central battery and mind-control
   both at once; the battery floods 3 of 4 quadrants until drained (reference,
   [QT]).
4. **Charging Station** (E695): kill Security Sentinels and charge the teleporter
   panel to 100 (derived).
5. **Trial of Endurance** (E676): race to Security Hub Sigma, activate the
   teleporter, breach the Elder Vault (derived); a gauntlet of continuous adds
   (reference, [QT]).
6. **Calidor Antevian** in Security Hub Sigma.

Rival acolyte teams race you; killing them gains time but makes the final boss
stronger (reference, [QT]); difficulty tailors to the group's earlier medals
(reference, [DD]).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 672 "The Truth Will Set You Free" (type 11, zone 4593):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 4357 | TalkTo | 0 | TG12392 |  | 0 | main | Talk to $(creature=68376): Talk to $(creature=68376) near the shore |
| 4563 | TimedWin | 0 | TG12392 |  | 0 | main, 30s limit | Listen to $p(creature=68376) speech |
| 4564 | Exterminate | 0 | TG12392 |  | 0 | main | Protect $(creature=68376) |

Public event 673 "Levian Bay Adventure" (type 18, zone 4593):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 4358 | Script | 1 | TG7845 |  | 0 | main | Survive the Trials |
| 4359 | KillEventObjectiveUnit | 1 |  |  | 0 | main | Kill $(creature=67701): Kill $(creature=67701) in Security Hub Sigma |
| 4360 | Exterminate | 0 |  |  | 0 | main | Kill Your Competition |
| 4361 | Exterminate | 0 |  |  | 0 | main | Kill Your Competition |
| 4376 | Script | 0 |  |  | 0 | main |  |
| 4377 | Script | 0 |  |  | 0 | main |  |
| 4629 | ScriptWithoutCount | 0 |  |  | 0 | main, 45s limit | Quickly Engage Your Competition |
| 4638 | Script | 0 |  |  | 0 | main, 240s limit | Stop your Competitors: Prevent your Competitors from gaining access to Security Hub Sigma |
| 4652 | ParticipantsInTriggerVolume | 0 | TG8087 |  | 0 | main | Confront $(creature=67701): Confront $(creature=67701) in Security Hub Sigma |
| 4689 | TimedWin | 0 | TG12392 |  | 0 | main, 38s limit | Meet with $(creature=67701) |
| 4713 | Script | 1 |  |  | 0 | main | Complete the Trial of Will |
| 4714 | Script | 1 |  | WL48411 (-2702.3, -1067.7, -6011.7) r2 | 0 | main | Complete the Trial of Cunning |
| 4715 | Script | 1 |  |  | 0 | main | Complete the Trial of Endurance |
| 5188 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the adventure: Guide the rookie through the adventure for extra rewards! |
| 5243 | Script | 1 |  |  | 0 | main |  |
| 5244 | Script | 1 |  |  | 0 | main |  |
| 5245 | Script | 1 |  |  | 0 | main |  |

Public event 674 "Trial of Will" (type 11, zone 4593, parent event 673):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 4362 | ParticipantsInTriggerVolume | 0 | TG8051: 51947, 51949, 51950 |  | 0 | main | Race to the $p(creature=67704) cave |
| 4363 | TalkTo | 1 | TG12260 |  | 0 | main | Speak with the $(creature=67704) |
| 4364 | Script | 3 |  |  | 0 | main | Defeat waves of augmented Malverine: Defeat waves of augmented Malverine in the cave |
| 4569 | Exterminate | 0 |  |  | 0 | main | Malverine pack |
| 4672 | TimedWin | 1 |  |  | 0 | main, 28s limit | Listen to the $(creature=67704) |

Public event 675 "Trial of Cunning" (type 11, zone 4593, parent event 673):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 4365 | ParticipantsInTriggerVolume | 0 | TG8060: 53153 | WL49584 (-2682.9, -1067.7, -6023.7) | 0 | main | Quickly Locate the Augmented Canimids |
| 4366 | Script | 1 |  |  | 0 | main | Gain control of $(creature=68206) and $(creature=68207) |
| 4368 | ParticipantsInTriggerVolume | 0 | TG7848: 24025 | WL48411 (-2702.3, -1067.7, -6011.7) r2 | 0 | main | Use the Canimid Tunnel to enter Star-Comm Station |

Public event 676 "Trial of Endurance" (type 11, zone 4593, parent event 673):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 4367 | ParticipantsInTriggerVolume | 0 | TG7849 |  | 0 | main | Race to the entrance to Security Hub Sigma |
| 4369 | Script | 0 |  |  | 0 | main | Activate the teleporter to Security Hub Sigma |
| 4435 | ParticipantsInTriggerVolume | 0 | TG7880: 50377, 50402, 50431, 50439, 50853, 50854 |  | 0 | main | Breach the Elder Vault |

Public event 695 "Charging Station" (type 11, zone 4593, parent event 673):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 4433 | Script | 1 |  |  | 0 | main | Kill $m(creature=67932): Kill $m(creature=67932) to get them to drop batteries |
| 4440 | Script | 100 |  |  | 0 | main | Charge the $(creature=67937): Charge the $(creature=67937) using $m(creature=67933) from destroyed $m(creature=67932) |
| 4695 | TimedWin | 0 |  |  | 0 | main, 18s limit | Listen to the $(creature=67704) |

## Encounters

**Calidor Antevian** (67701; wave-grid variant 69135) (derived). Prime, 1,175,000
HP (reference, Jabbithole npc page). Four batteries around the room. **Variance
Protocol**: player-centred tendrils; do not interrupt. **Point of Division**: six
interrupts for a Moment of Opportunity; if not interrupted, large lines fire
constantly. **Fractured Symmetry**: a waltz-like moving pattern (3 out, 3 in) that
disarms. **Siphoning Power**: he drains the batteries to heal behind a shield; send
four players to drain them first (reference, [QT]). Client spells "[W] Variance
Protocol", "[S] Point of Divison", "Teleport - Calidor Antevian" (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Corrupt Logic | 78137 |   |  | dmg magic 1.5 | `Corrupt Logic - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Teleport | 78140 |   | cast 0.5s | teleport WL49323, forced move, Stun 8s, InterruptArmor=-1 | `Teleport - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Siphoning Power | 78141 |   | cast 20s | dmg magic 0, npc delay 1200ms | `Calidor Charge - Siphoning Power - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Disable Batteries | 78145 |   |  |  | `Disable Batteries - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Morbid Theorem | 78180 |   |  | AssaultRating=1.02, prop42=1.02 | `Logic Spike (Buff) - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Terminus Blast | 78229 |   | cd 10s | npc delay 2000ms, ->s78230, ->s79529, ->s79530, ->s79531, ->s79532 | `Calidor Blast (Base) - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Terminus Blast | 78230 |   |  | dmg magic 2/2/2 | `Calidor Blast (Proxy) - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Fractured Symmetry | 78263 | TD14592 (square 16w x 16l) | cast 0.75s | dmg tech 5, Subdue 12s | `Fractured Symmetry - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Fractured Symmetry | 78315 |   | cast 9.75s | InterruptArmor=-1, npc delay 1000ms | `Fractured Symmetry (Cast) - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Fractured Symmetry | 78316 |   |  |  | `Fractured Symmetry (End) - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Variance Protocol | 78673 |   | cast 1.5s | dmg tech 1.97, Disorient 5s, MoveSpeed=2 | `Variance Protocol - Base- Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Variance Protocol | 78674 | TD14685+6 (circle r3; square 2.5w x 15l x2; square 2.5w x 5l x4) | cast 1.866s | dmg tech 3, npc delay 1000ms | `Variance Protocol - Field - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Buffering | 78675 |   | cast 3s | ->s78676, npc delay 1200ms | `Overclock (Base) - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Buffering | 78676 |   |  | scale, AssaultRating=1.25, prop101=2, MoveSpeed=1.1 | `Overclock (Proxy) - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Point of Divison | 78677 | TD14695+18 (rect 5w x 35l x18; circle r5) | cast 6.25s | dmg phys 4.33, npc delay 7000ms | `Point of Divison - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Terminus Blast | 79529 |   |  | dmg magic 0.12/0.12/0.12 | `Calidor Blast (Proxy) - Weak 1 - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Terminus Blast | 79530 |   |  | dmg magic 0.25/0.25/0.25 | `Calidor Blast (Proxy) - Weak 2 - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Terminus Blast | 79531 |   |  | dmg magic 0.5/0.5/0.5 | `Calidor Blast (Proxy) - Weak 3 - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Terminus Blast | 79532 |   |  | dmg magic 0.75/0.75/0.75 | `Calidor Blast (Proxy) - Weak 4 - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |

**Varmintron and Gopherzoid** (68206, 68207): The Canimid Express (burrow, then a
line), Eldan Excavation (large circles), Whirlwind (slow chase) (reference, [QT]).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| The Canimid Express | 77621 | TD14442+2 (circle r5; ring 5-8; ring 6-10) | cast 1.5s, cd 16s | dmg phys 2/4/3, npc delay 1200ms, forced move | `The Canimid Express - Setpiece 2 - Varmintron/Gopherzoid - Levian Bay Adventure` | derived |
| Chomp | 77624 |   |  | dmg phys 1 | `Chomp - Setpiece 2 - Varmintron/Gopherzoid - Levian Bay Adventure` | derived |
| Bite | 77625 |   |  | dmg phys 1 | `Bite - Setpiece 2 - Varmintron/Gopherzoid - Levian Bay Adventure` | derived |
| Eldan Excavation | 77626 |   | cast 7.9s, chan 8.4s, cd 24s | npc delay 1200ms, ->s77627, ->s77632, ->s77638, ->s77639, ->s77640, ->s77641, ->s77642, ->s77643, ->s77644, ->s77645, ->s77646, ->s77647, ->s77648, ->s77649, ->s77650, ->s77651 | `Eldan Excavation (Base) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77627 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 0) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77632 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 1) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77638 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 2) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77639 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 3) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77640 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 4) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77641 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 5) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77642 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 6) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77643 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 7) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77644 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 8) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77645 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 9) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77646 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 10) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77647 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 11) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77648 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 12) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77649 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 13) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77650 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 14) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Eldan Excavation | 77651 | TD14446 (circle r8) | cast 1.5s | dmg phys 3.2 | `Eldan Excavation (Proxy 15) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Rock Barrage | 77668 |   | cast 7.3s, chan 7.3s, cd 8s | ->s77677, npc delay 1600ms | `Rock Barrage (Base) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Rock Barrage | 77677 | TD14468+1 (rect 6w x 30l; circle r3) | chan 7.3s | dmg phys 1/3 | `Rock Barrage (Proxy 2.1) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Rock Barrage | 77678 | TD14471+1 (rect 6w x 30l; circle r3) | chan 7.3s | dmg phys 1/3 | `Rock Barrage (Proxy 2.2) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Rock Barrage | 77679 | TD14472+1 (rect 6w x 30l; circle r3) | chan 7.3s | dmg phys 1/3 | `Rock Barrage (Proxy 2.3) - Setpiece 2 - Varmintron - Levian Bay Adventure` | derived |
| Earthen Wave | 77707 | TD14485 (rect 4w x 48l) | cast 2.9s, cd 8s | ->s77708, npc delay 1500ms | `Earthen Wave (Base) - Gopherzoid - Levian Bay Adventure` | derived |
| Earthen Wave | 77708 | TD14484 (rect 4w x 8l) |  | dmg phys 4, forced move | `Earthen Wave (Proxy) - Gopherzoid - Levian Bay Adventure` | derived |
| Augmented Tempest | 77738 | TD14495+1 (circle r10 x2) | cast 4s | dmg phys 2, forced move, MoveSpeed=0.2 | `Augmented Tempest - Gopherzoid - Levian Bay Adventure` | derived |
| Recharging | 77781 |   | cast 10s | despawn | `Recharging - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Discharge | 77785 | TD14497+1 (pie r50 90deg x2) | cast 4s | dmg tech DoT 0, ->s77815 | `Discharge (Proxy 1) - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Overcharged | 77790 |   |  | AssaultRating=1.05 | `Overcharged (Buff) - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Discharge | 77810 | TD14503+1 (pie r50 90deg x2) | cast 4s | dmg tech DoT 0, ->s77816 | `Discharge (Proxy 2) - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Discharge | 77811 | TD14505+1 (pie r50 90deg x2) | cast 4s | dmg tech DoT 0, ->s77817 | `Discharge (Proxy 3) - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Discharge | 77812 | TD14507+1 (pie r50 90deg x2) | cast 4s | dmg tech DoT 0, ->s77818 | `Discharge (Proxy 4) - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Overcharge | 77815 | TD14511 (pie r50 90deg) |  | ->s77790 | `Overcharge (Proxy 1) - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Overcharge | 77816 | TD14512 (pie r50 90deg) |  | ->s77790 | `Overcharge (Proxy 2) - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Overcharge | 77817 | TD14513 (pie r50 90deg) |  | ->s77790 | `Overcharge (Proxy 3) - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Overcharge | 77818 | TD14514 (pie r50 90deg) |  | ->s77790 | `Overcharge (Proxy 4) - Varmintron/Gopherzoid - Setpiece 2 - Levian Bay Adventure` | derived |
| Clear Head | 78324 |   | cast 1s |  | `End Mind Control - Setpiece 2 - Levian Bay Adventure` | derived |

**Rival acolytes** (reference, [JH]): Shan Barkheart, Kovrin Ulovic, Virna Cutter,
Dorgo, Zekoza, Lonia Stemthorn, Vekza, Lady Vaerin, Novox, Lia Zalkadec, Mogar,
Zolga Ovatos, "Needles" Nightwick, Daxen, Barek the Brick (67574), Jeck
Darkthistle, Hevruk, "Killswitch" Calex, Durazen, "Psycho" Tziti. They use player
class kits (derived: "Levian Bay Adventure - DPS Warrior", "(at) Esper - Soothe"
and similar spells, in the appendix).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Technopathy | 76094 |   |  | ->s76096, ->s76099, ->s78243 | `Technopathy (base) - Levian Bay Adventure` | derived |
| Draining Energies | 76096 |   | chan 5s | ->s76100, ->s79388 | `Technopathy (charge) - Levian Bay Adventure` | derived |
| Communing | 76099 |   | chan 5s | ->s76105, ->s79388 | `Technopathy (expend) - Levian Bay Adventure` | derived |
| Power Cell | 76113 |   |  |  | `Power Cell - Charging Station - Levian Bay Adventure` | derived |
| Charge Power Cells | 76114 |   | chan 1s | ->s76113 | `Power Cell - Charging Station - Levian Bay Adventure` | derived |
| Drain Energies | 76190 |   |  | ->s79388 | `Technopathy - Drain Energies - Levian Bay Adventure` | derived |
| Dark Technopathy | 78240 |   | chan 5s, cd 25s | ->s78244 | `Dark Technopathy (prodigy base) - Prodigy Calex - Levian Bay Adventure` | derived |
| Energy Release | 78241 |   | cast 10s | dmg tech 0.1/0.1 | `Dark Technopathy (prodigy proxy) - Prodigy Calex - Levian Bay Adventure` | derived |
| Draining Dark Energies | 78243 |   | chan 5s | ->s78248 | `Dark Technopathy (player base) - Prodigy Calex - Levian Bay Adventure` | derived |
| Dark Energies | 78244 |   | chan 5s |  | `Dark Technopathy (prodigy charge) - Prodigy Calex - Levian Bay Adventure` | derived |
| Dark Energies | 78248 |   | chan 5s |  | `Dark Technopathy (player charge) - Prodigy Calex - Levian Bay Adventure` | derived |
| Energy Release | 78252 |   | cast 7s | dmg tech 0.1/0.1 | `Dark Technopathy (player proxy) - Prodigy Calex - Levian Bay Adventure` | derived |
| Charge Target | 79088 |   |  |  | `Charge Target (Eldan Pylon) - Flavor - Levian Bay Adventure` | derived |
| Charge Target | 79089 |   |  |  | `Charge Target (Eldan Battery) - Flavor - Levian Bay Adventure` | derived |
| Communing | 79242 |   | chan 5s, cd 5s |  | `Vignette 1 Technopathy - Levian Bay Adventure` | derived |
| Logic Aura | 79388 |   |  |  | `Logic Aura - Technopathy (VFX) - Levian Bay Adventure` | derived |
| Communing | 79433 |   | chan 5s, cd 5s |  | `Vignette 2 Technopathy - Levian Bay Adventure` | derived |
| Clear Head | 79487 |   | cast 5s |  | `Clear Head - Technopathy (break) Setpiece 1 - Levian Bay Adventure` | derived |

## Trash

Augmented Darkclaw, Rootflayer, Deathcap, Rockpaw; Fogtalon Flayer/Thresher;
Seaside Tunneler/Crusher; Active/Inactive Constructs (reference, [JH]).

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 67574 | Barek the Brick | `Barek the Brick - Granok (M) Tank Prodigy - Tribute - Levian Bay Adventure` | 50 | Group Prime | 21 (Tank) | 1355 |
| 67575 | Dorgo | `Dorgo - Chua (M) Tank Engineer - Tribute - Levian Bay Adventure` | 50 | Group Prime | 21 (Tank) | 1355 |
| 67576 | Lady Vaerin | `Lady Vaerin - Human (F) Tank Warrior - Tribute - Levian Bay Adventure` | 50 | Group Prime | 21 (Tank) | 1355 |
| 67577 | Zekoza | `Zekoza - Draken (M) Tank Stalker - Tribute - Levian Bay Adventure` | 50 | Group Prime | 21 (Tank) | 1355 |
| 67578 | "Needles" Nightwick | `"Needles" Nightwick - Human (M) Healer Prodigy - Tribute - Levian Bay Adventure` | 50 | Group Prime | 8 (DefensiveHealer) | 1355 |
| 67579 | Lia Zalkadec | `Lia Zalkadec - Mordesh (F) Healer Spellslinger - Tribute - Levian Bay Adventure` | 50 | Group Prime | 5 (OffensiveHealer) | 1355 |
| 67580 | Shan Barkheart | `Shan Barkheart - Aurin (M) Healer Esper - Tribute - Levian Bay Adventure` | 50 | Group Prime | 5 (OffensiveHealer) | 1355 |
| 67581 | Daxen | `Daxen - Mechari (F) Healer Medic - Tribute - Levian Bay Adventure` | 50 | Group Prime | 5 (OffensiveHealer) | 1355 |
| 67582 | "Psycho" Tziti | `"Psycho" Tziti - Chua (M) DPS Prodigy - Tribute - Levian Bay Adventure` | 50 | Group Prime | 5 (OffensiveHealer) | 1355 |
| 67583 | "Killswitch" Calex | `"Killswitch" Calex - Mechari (F) DPS Prodigy - Tribute - Levian Bay Adventure` | 50 | Group Prime | 13 (RangedDPS) | 1355 |
| 67584 | Mogar | `Mogar - Granok (F) DPS Engineer - Tribute - Levian Bay Adventure` | 50 | Group Prime | 13 (RangedDPS) | 1355 |
| 67585 | Vekza | `Vekza - Draken (F) DPS Spellslinger - Tribute - Levian Bay Adventure` | 50 | Group Prime | 13 (RangedDPS) | 1355 |
| 67586 | Kovrin Ulovic | `Kovrin Ulovic - Mordesh (M) DPS Medic - Tribute - Levian Bay Adventure` | 50 | Group Prime | 13 (RangedDPS) | 1355 |
| 67587 | Lonia Stemthorn | `Lonia Stemthorn - Aurin (F) DPS Esper - Tribute - Levian Bay Adventure` | 50 | Group Prime | 13 (RangedDPS) | 1355 |
| 67588 | Novox | `Novox - Mechari (M) DPS Engineer - Tribute - Levian Bay Adventure` | 50 | Group Prime | 13 (RangedDPS) | 1355 |
| 67589 | Durazen | `Durazen - Draken (M) DPS Warrior - Tribute - Levian Bay Adventure` | 50 | Group Prime | 11 (MeleeDPS) | 1355 |
| 67590 | Virna Cutter | `Virna Cutter - Human (F) DPS Spellslinger - Tribute - Levian Bay Adventure` | 50 | Group Prime | 14 (RangedDPS) | 1355 |
| 67591 | Zolga Ovatos | `Zolga Ovatos - Mordesh (F) DPS Stalker - Tribute - Levian Bay Adventure` | 50 | Group Prime | 10 (MeleeDPS) | 1355 |
| 67592 | Hevruk | `Hevruk - Granok (M) DPS Warrior - Tribute - Levian Bay Adventure` | 50 | Group Prime | 10 (MeleeDPS) | 1355 |
| 67593 | Jeck Darkthistle | `Jeck Darkthistle - Aurin (M) DPS Stalker - Tribute - Levian Bay Adventure` | 50 | Group Prime | 10 (MeleeDPS) | 1355 |
| 67701 | Calidor Antevian | `Calidor Antevian - Final Boss - Levian Bay Adventure` | 50 | Group Prime | 13 (RangedDPS) | 821 |
| 67704 | Grand Evocator | `Grand Evocator - Levian Bay Adventure` | 50 | Group Prime | 8 (DefensiveHealer) | 1393 |
| 69135 | Calidor Antevian | `Calidor Antevian (Wave Grid) - Final Boss - Levian Bay Adventure` | 50 | Group Prime | 13 (RangedDPS) | 821 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 67599 | Inactive Construct | `Inactive Eldan Construct - Interactable - Levian Bay Adventure` | 50 | Group Superior | 20 (Tank) | 1277 |
| 67602 | Unstable Node | `Unstable Node - Interactable - Levian Bay Adventure` | 50 | Group Superior | 10 (MeleeDPS) | 219 |
| 67694 | Hill Runner | `Hill Runner - Stage 1 - Levian Bay Adventure` | 50 | Group Superior | 20 (Tank) | 1357 |
| 67698 | Rockside Growler | `Rockside Growler - Stage 1 - Levian Bay Adventure` | 50 | Group Superior | 20 (Tank) | 1357 |
| 68206 | Varmintron | `[Boss] Varmintron - Setpiece 2 - Levian Bay Adventure` | 50 | Group Superior | 10 (MeleeDPS) | 1357 |
| 68207 | Gopherzoid | `[Boss] Gopherzoid - Setpiece 2 - Levian Bay Adventure` | 50 | Group Superior | 10 (MeleeDPS) | 1357 |
| 68325 | Augmented Darkclaw Alpha | `Augmented Darkclaw Alpha - Setpiece 1 - Levian Bay Adventure` | 50 | Group Superior | 11 (MeleeDPS) | 1357 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 53153 | Supply Thief | `Supply Thief - Malgrave Adventure` | 50 | Group Fodder | 20 (Tank) | 218 |
| 67691 | Seaside Tunneler | `Seaside Tunneler - Stage 1 - Levian Bay Adventure` | 50 | Group Challenger | 1 (Bruiser) | 1357 |
| 67692 | Seaside Crusher | `Seaside Crusher - Stage 1 - Levian Bay Adventure` | 50 | Group Challenger | 10 (MeleeDPS) | 1357 |
| 67696 | Mottled Fur Alpha | `Mottled Fur Alpha - Stage 1 - Levian Bay Adventure` | 50 | Group Grunt | 20 (Tank) | 1357 |
| 67697 | Mottled Fur Beta | `Mottled Fur Beta - Stage 1 - Levian Bay Adventure` | 50 | Group Grunt | 10 (MeleeDPS) | 1357 |
| 67699 | Augmented Swiftfang Alpha | `[Unused] Augmented Swiftfang Alpha - Setpiece 1 - Levian Bay Adventure` | 50 | Group Minion | 20 (Tank) | 1357 |
| 67700 | Augmented Swiftfang Beta | `Augmented Swiftfang Beta - Setpeice 1 - Levian Bay Adventure` | 50 | Group Fodder | 10 (MeleeDPS) | 1357 |
| 67747 | Augmented Ravager | `Augmented Wildclaw Ravager - Stage 2 - Levian Bay Adventure` | 50 | Group Challenger | 11 (MeleeDPS) | 1357 |
| 67748 | Fogtalon Flayer | `Fogtalon Flayer - Stage 2 - Levian Bay Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 1357 |
| 67749 | Fogtalon Thresher | `Fogtalon Thresher - Stage 2 - Levian Bay Adventure` | 50 | Group Minion | 11 (MeleeDPS) | 1357 |
| 67750 | Augmented Deathcap | `Augmented Deathcap - Stage 2 - Levian Bay Adventure` | 50 | Group Grunt | 4 (OffensiveHealer) | 1357 |
| 67751 | Augmented Rootflayer | `Augmented Rootflayer - Stage 2 - Levian Bay Adventure` | 50 | Group Grunt | 4 (OffensiveHealer) | 1357 |
| 67752 | Augmented Rockpaw | `Augmented Rockpaw - Stage 1 - Levian Bay Adventure` | 50 | Group Challenger | 21 (Tank) | 1357 |
| 67754 | Elder Sentry | `Elder Sentry - Stage 3 - Levian Bay Adventure` | 50 | Group Minion | 13 (RangedDPS) | 1358 |
| 67755 | Elder Augmentor | `Elder Augmentor - Stage 3 - Levian Bay Adventure` | 50 | Group Grunt | 11 (MeleeDPS) | 1358 |
| 67756 | Elder Sentinel | `Elder Sentinel - Stage 3 - Levian Bay Adventure` | 50 | Group Challenger | 21 (Tank) | 1358 |
| 67782 | Repairbot | `Engineer Pet - Repair Bot - Levian Bay Adventure` | 50 | Group Grunt | 4 (OffensiveHealer) | 1355 |
| 67932 | Security Sentinel | `Security Sentinel - Setpiece 3 - Levian Bay Adventure` | 50 | Group Challenger | 20 (Tank) | 1358 |
| 67945 | Augmented Stalker | `Augmented Stalker - Setpiece 3 - Levian Bay Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 1357 |
| 68326 | Augmented Darkclaw Beta | `Augmented Darkclaw Beta - Setpiece 1 - Levian Bay Adventure` | 50 | Group Grunt | 11 (MeleeDPS) | 1357 |
| 68337 | Augmented Darkclaw Runt | `Augmented Darkclaw Runt - Setpiece 1 - Levian Bay Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 1357 |
| 68471 | Augmented Star-Comm Brawler | `Augmented Star-Comm Brawler - Stage 3 - Levian Bay Adventure` | 50 | Group Grunt | 11 (MeleeDPS) | 1357 |
| 68473 | Augmented Star-Comm Shaman | `Augmented Star-Comm Shaman - Stage 3 - Levian Bay Adventure` | 50 | Group Challenger | 13 (RangedDPS) | 1357 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 50377 | Mysterious Portal | `Mysterious Portal - Drusera Instance 1 - w2173 (Exile)` | 1 | Fodder | 29 (Townie) | 219 |
| 50402 | Mysterious Portal | `Mysterious Portal - Drusera Instance 1 - w2173 (Dominion)` | 1 | Fodder | 29 (Townie) | 219 |
| 50431 | Mysterious Portal | `Mysterious Portal - Drusera Instance 2 - w2189 (Exile)` | 1 | Fodder | 29 (Townie) | 219 |
| 50439 | Mysterious Portal | `Mysterious Portal - Drusera Instance 2 - w2189 (Dominion)` | 1 | Fodder | 29 (Townie) | 219 |
| 50853 | Mysterious Portal | `Mysterious Portal - Drusera Instance 3 - w2352 (Exile)` | 1 | Fodder | 29 (Townie) | 219 |
| 50854 | Mysterious Portal | `Mysterious Portal - Drusera Instance 3 - w2352 (Dominion)` | 1 | Fodder | 29 (Townie) | 219 |
| 67481 | Eldan Pylon | `Eldan Pylon - Charger - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 219 |
| 67482 | Eldan Battery{p:Eldan Batteries} | `Eldan Battery - Charger - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 219 |
| 67601 | Fauna Subjugator | `Fauna Subjugator - Interactable - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 219 |
| 67603 | Vulnerability Analyzer | `Vulnerability Analyzer - Interactable - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 219 |
| 67604 | Defense Turret | `[Unused] Defense Turret - Interactable - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 218 |
| 67695 | Smoldering Ground | `Smoldering Ground - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 67904 | Teleport Pad | `Teleport Pad - Sublevel Theta - Exit - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 67905 | Teleport Pad | `Teleport Pad - Elder Vault - Entrance - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 67906 | Teleport Pad | `Teleport Pad - Elder Vault - Exit - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 67908 | Tunnel to Sublevel Theta | `Tunnel to Sublevel Theta - Setpiece 2 - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 67909 | Exit to Star-Comm Station | `Exit to Star-Comm Station - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 67933 | Battery Pack | `Battery Pack - Setpiece 3 - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 219 |
| 67937 | Teleporter Control Panel | `Teleporter Control Panel - Interactable - Setpiece 3 - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 219 |
| 68343 | Force Field | `Forcefield - Setpiece 1 - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 68376 | Herald Anku'mar | `Herald Anku'mar - Intro - Levian Bay Adventure` | 50 | Challenger | 25 (Townie) | 1377 |
| 68558 | Security Grid | `Security Grid - Interactable Hazard - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 218 |
| 68565 | Malfunctioning Thumper | `Malfunctioning Thumper - Interactable - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 218 |
| 68572 | Collapsing Tunnel | `Collapsing Tunnel - Hazard - Levian Bay Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 68573 | Impact Site | `Impact Site - Hazard - Levian Bay Adventure` | 50 |  | 25 (Townie) | 219 |
| 68600 | Overcharged Battery{p:Overcharged Batteries} | `Overcharged Battery - Setpiece 2 - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 219 |
| 68606 | Grapple Beam Receptacle | `Grapple Beam Receptacle - Interactable - Levian Bay Adventure` | 50 |  | 29 (Townie) | 219 |
| 68613 | Security Plate | `Security Plate - Hazard - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 218 |
| 68615 | Security Plate | `Security Plate v2 - Interactable - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 218 |
| 68625 | Security Control Panel Alpha | `Control Panel A - Hazard Room - Levian Bay Adventure` | 50 |  | 29 (Townie) | 219 |
| 68626 | Security Control Panel Beta | `Control Panel B - Hazard Room - Levian Bay Adventure` | 50 |  | 29 (Townie) | 219 |
| 68628 | Security Control Panel Gamma | `Control Panel C - Hazard Room - Levian Bay Adventure` | 50 |  | 29 (Townie) | 219 |
| 68647 | Force Field | `Forcefield - Hazard Room - Levian Bay Adventure` | 50 |  | 29 (Townie) | 219 |
| 68732 | Varmintron | `Varmintron - DEAD Flavor - Levian Bay Adventure` | 50 |  | 29 (Townie) | 1357 |
| 68733 | Gopherzoid | `Gopherzoid - DEAD Flavor - Levian Bay Adventure` | 50 |  | 29 (Townie) | 1357 |
| 68997 | Overcharged Battery{p:Overcharged Batteries} | `Overcharged Battery - Calidor Antevian - Final Boss - Levian Bay Adventure` | 50 | Fodder | 29 (Townie) | 219 |
| 69006 | Eldan Security Beam | `Eldan Security Beam (source) - Hazard - Levian Bay Adventure` | 50 | Minion | 25 (Townie) | 219 |
| 69007 | Eldan Security Beam | `Eldan Security Beam (target) - Hazard - Levian Bay Adventure` | 50 | Minion | 25 (Townie) | 219 |
| 69136 | Spirit of "Killswitch" Calex | `Spirit of "Killswitch" Calex - Levian Bay Adventure` | 50 | Group Prime | 29 (Townie) | 219 |
| 69201 | Cargo Ship | `Cargo Ship - Intro - Levian Bay Adventure` | 50 | Minion | 29 (Townie) | 219 |
| 69389 | Seaspine Jabbit | `Jabbit - Critter - Levian Bay Adventure` | 1 | Fodder | 3 (Commander) | 174 |
| 69656 | Dome Force Field | `Dome Forcefield - Setpiece 2 - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 69692 | Door | `Door - Calidor Antevian - Final Boss - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 69804 | Avra Darkos | `Avra Darkos - Hologram Flavor - Levian Bay Adventure` | 60 | Raid Superior (40 Man) | 23 (Townie) | 171 |
| 69805 | Axis Pheydra | `Axis Pheydra - Hologram Flavor - Levian Bay Adventure` | 60 | Raid Superior (40 Man) | 23 (Townie) | 170 |
| 69994 | Augmented Darkclaw | `Augmented Darkclaw - Vignette 1 - Levian Bay Adventure` | 50 | Superior | 11 (MeleeDPS) | 1357 |
| 70155 | Force Field | `Forcefield - Vignette Setpiece 2 - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |
| 70156 | Invisible Guy | `Invisible Guy - Vignette 2 - Levian Bay Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 70206 | Scanner | `Scanner - Setpiece 3 - Levian Bay Adventure` | 1 |  | 29 (Townie) | 219 |

## Rewards and medals

Gear on par with low-end veteran dungeon gear, unique to the adventure; gold earns
high-end gadgets (reference, [DD]). Medal thresholds not found. Achievement
category 330 (derived).

On the server Calidor's defeat gives the group two or three of the adventure's own items and the medal one to three more;
the rival teams and group minibosses can drop one (`docs/design/designed-values.md`, "Loot").

## Open questions

1. Entrance position (the way in from Star-Comm Basin has no capture, #309); the rival-team AI and the race timing beyond the table's 45 s and 240 s.
2. Medal thresholds (none found).
3. How rival kills scale Calidor (ours: 10 percent health and 8 percent damage a team).

## Implementation status (2026-10-13)

Built to **Level 2** (`docs/research/2026-10-13-bay-of-betrayal.md`; client test #339, leftovers #334-#338; data and generator: `bay-of-betrayal.json`,
`tools/research/bay.py`; the choices: `docs/design/designed-values.md`, "The Bay of Betrayal").

**What the tables settled that this document had as open questions (derived).** The QuestDirection rows 2376-2381 order the anchors of the map from the shore to Calidor: the
shore, the forest and the Stalker's Den (49003-49005, 49582, 49583, 48410), Seaspine Point (48641), the Star-Comm hall (49324-49335, 49584) and the canimid tunnel (48411), Sublevel
Theta (48412, 49574, 49575, 48413), the Elder Vault (49576, 49577, 49580, 48619, 48420), Security Hub Sigma (48408, 49578, 49579, 48409). The batteries of the rivals' balcony
(48608-48613) are 37.7 higher than the hall ("run upstairs", [QT]). The three tiers of Fractured Symmetry (Spell4 78263 / 79402 / 79403 and their casts) are the tailored
difficulty; the five Terminus Blast rows are the five states of the batteries; the Discharge rows are the four quadrants; the Defense Grid, Defense Plate and Thumping rows are the
corridors. Of the machines only the three security panels, the grapple receptacle and the Teleporter Control Panel have an activate spell: the pylons, batteries, constructs and the rest are
targets of the player's Technopathy (Spell4 76094), which is on the event tracker for the whole run (#336).

| Part | Level | What stops it there |
|---|---|---|
| Entry, arrival, exit, no lockout | 1 | the way in from Star-Comm Basin has no capture |
| The run, the trials, Technopathy, the rival teams, the canimids, the corridors, the gauntlet, Calidor, medals | 2 | places and numbers are guesses (#335-#338); whether the original showed Technopathy on the tracker or on a bar of its own is open |
| Loot | 1 | group boss tier |

## Appendix: other derived abilities


#### Rival acolytes

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Overcharged | 76100 |   |  | Stun 2s | `Attunement (overcharged) - Levian Bay Adventure` | derived |
| Exhausted | 76105 |   |  | Stun 2s | `Attunement (exhausted) - Levian Bay Adventure` | derived |
| Charged Particles | 76205 |   |  | ->s79408 | `Charged Particles - Levian Bay Adventure` | derived |
| Remove Charged Particles | 76208 |   |  | ->s79408 | `Remove Charged Particles - Levian Bay Adventure` | derived |
| Unstable Explosion | 76218 | TD1371 (circle r10) | cast 3s | dmg tech 0, Knockdown 2s, summon c67695, despawn, prop8=0 | `Unstable Explosion - Interactable - Levian Bay Adventure` | derived |
| Expose Weakness | 76225 | TD14069+1 (circle r10 x2) |  | Vulnerability, ->s77704 | `Exposed Weakness (base) - Interactable - Levian Bay Adventure` | derived |
| Homing Beacon | 76227 | TD13826 (circle r40) |  |  | `Homing Beacon - Interactable - Levian Bay Adventure` | derived |
| Bug Zapper | 76234 |   |  | dmg tech DoT 0.75, ->s76235 | `Bug Zapper (base) - Hazard - Levian Bay Adventure` | derived |
| Bug Zapper | 76235 | TD14074 (circle r5) |  | dmg tech 0.75 | `Bug Zapper (visuals) - Hazard - Levian Bay Adventure` | derived |
| Activated Construct | 76253 |   |  |  | `Activated Construct - Levian Bay Adventure` | derived |
| Standby Construct | 76254 |   |  |  | `Standby Construct - Levian Bay Adventure` | derived |
| Ricochet | 76443 | TD3509+1 (rect 3w x 19l x2) | cast 1.25s, cd 6s | dmg phys 13.72, ->s76444 | `(at) Engineer - Ricochet (base) - Levian Bay Adventure` | derived |
| Ricochet | 76444 |   |  | dmg phys 13.72 | `(at) Engineer - Ricochet (damage) - Levian Bay Adventure` | derived |
| Unsteady Miasma | 76445 | TD2882+2 (rect 3w x 24l x2; circle r6.5) |  | ->s76446 | `(at) Engineer - Unsteady Miasma (base) - Levian Bay Adventure` | derived |
| Unsteady Miasma | 76446 | TD4736+1 (circle r6.5 x2) | chan 6s | ->s76447 | `(at) Engineer - Unsteady Miasma (field) - Levian Bay Adventure` | derived |
| Unsteady Miasma | 76447 |   |  | dmg tech 2.24 | `(at) Engineer - Unsteady Miasma (debuff) - Levian Bay Adventure` | derived |
| Particle Ejector | 76449 | TD284+1 (cone 25l 30deg x2) | chan 3s | dmg tech 6.59, MoveSpeed=0.75 | `(at) Engineer - Particle Ejector - Levian Bay Adventure` | derived |
| Boosted Armor | 76452 |   |  | proc | `(at) Engineer - Boosted Armor (base) - Levian Bay Adventure` | derived |
| Boosted Armor | 76453 |   |  | prop42=1.12 | `(at) Engineer - Boosted Armor (buff) - Levian Bay Adventure` | derived |
| Repairbot | 76454 | TD9457+2 (circle r1.2; circle r0.9; circle r0.8) | cd 45s | summon c67782 | `(at) Engineer - Repair Bot - Levian Bay Adventure` | derived |
| Reckless Dash | 76455 |   | chan 6s |  | `(at) Engineer - Reckless Dash - Levian Bay Adventure` | derived |
| Dash | 76456 |   |  | ->s52677, ->s76455 | `(at) Engineer - Dash - Levian Bay Adventure` | derived |
| Relentless Strikes | 76461 |   | cast 2s | ->s76462, ->s76463, ->s76464 | `(at) Warrior - Relentless Strikes (base) - Levian Bay Adventure` | derived |
| Relentless Strikes | 76462 | TD168 (cone 7l 100deg) |  | ->s76465 | `(at) Warrior - Relentless Strikes 1 (base) - Levian Bay Adventure` | derived |
| Relentless Strikes | 76463 | TD168 (cone 7l 100deg) |  | ->s76466 | `(at) Warrior - Relentless Strikes 2 (base) - Levian Bay Adventure` | derived |
| Relentless Strikes | 76464 | TD168 (cone 7l 100deg) |  | ->s76467 | `(at) Warrior - Relentless Strikes 3 (base) - Levian Bay Adventure` | derived |
| Relentless Strikes | 76465 | TD2554 (cone 7l 120deg) |  | dmg phys 7.24 | `(at) Warrior - Relentless Strikes 1 (damage) - Levian Bay Adventure` | derived |
| Relentless Strikes | 76466 | TD2554 (cone 7l 120deg) |  | dmg phys 7.24 | `(at) Warrior - Relentless Strikes 2 (damage) - Levian Bay Adventure` | derived |
| Relentless Strikes | 76467 | TD2554 (cone 7l 120deg) |  | dmg phys 7.24 | `(at) Warrior - Relentless Strikes 3 (damage) - Levian Bay Adventure` | derived |
| Rampage | 76469 | TD168 (cone 7l 100deg) | cast 2s | ->s76472, ->s76475, ->s76476, ->s76477 | `(at) Warrior - Rampage (base) - Levian Bay Adventure` | derived |
| Rampage | 76470 |   |  | AssaultRating=1.02 | `(at) Warrior - Rampage (buff) - Levian Bay Adventure` | derived |
| Rampage | 76471 | TD168 (cone 7l 100deg) |  | dmg phys 13.03, ->s76470 | `(at) Warrior - Rampage 1 (damage) - Levian Bay Adventure` | derived |
| Rampage | 76472 | TD168 (cone 7l 100deg) |  | ->s76471 | `(at) Warrior - Rampage 1 (base) - Levian Bay Adventure` | derived |
| Rampage | 76475 | TD168 (cone 7l 100deg) |  | ->s76480 | `(at) Warrior - Rampage 2 (base) - Levian Bay Adventure` | derived |
| Rampage | 76476 | TD168 (cone 7l 100deg) |  | ->s76481 | `(at) Warrior - Rampage 3 (base) - Levian Bay Adventure` | derived |
| Rampage | 76477 | TD168 (cone 7l 100deg) |  | ->s76482 | `(at) Warrior - Rampage 4 (base) - Levian Bay Adventure` | derived |
| Rampage | 76480 | TD168 (cone 7l 100deg) |  | dmg phys 13.03, ->s76470 | `(at) Warrior - Rampage 2 (damage) - Levian Bay Adventure` | derived |
| Rampage | 76481 | TD168 (cone 7l 100deg) |  | dmg phys 13.03, ->s76470 | `(at) Warrior - Rampage 3 (damage) - Levian Bay Adventure` | derived |
| Rampage | 76482 | TD168 (cone 7l 100deg) |  | dmg phys 13.03, ->s76470 | `(at) Warrior - Rampage 4 (damage) - Levian Bay Adventure` | derived |
| Kick | 76484 | TD168 (cone 7l 100deg) | cd 15s | dmg phys 4.16, Knockdown 3s | `(at) Warrior - Kick - Levian Bay Adventure` | derived |
| Tremor | 76485 | TD1013+1 (rect 5w x 19l; circle r8) | cd 12s | ->s76486 | `(at) Warrior - Tremor (base) - Levian Bay Adventure` | derived |
| Tremor | 76486 | TD1015 (rect 5w x 20l) |  | ->s76487 | `(at) Warrior - Tremor (telegraph) - Levian Bay Adventure` | derived |
| Tremor | 76487 | TD1016 (circle r8) |  | dmg phys 21.2, Pushback | `(at) Warrior - Tremor (damage) - Levian Bay Adventure` | derived |
| Power Link | 76492 | TD1238 (circle r25) | cd 20s | prop138=1.14, prop139=1.14, prop140=1.14 | `(at) Warrior - Power Link - Levian Bay Adventure` | derived |
| Festering Blade | 76493 |   |  | proc | `(at) Warrior - Festering Blade - Levian Bay Adventure` | derived |
| Festering Blade | 76494 |   |  | Snare 5s | `(at) Warrior - Festering Blade (snare) - Levian Bay Adventure` | derived |
| Overdrive | 76495 |   | cd 20s | scale, prop163=0.9, DmgDealtPhys=1.25, DmgDealtTech=1.25, DmgDealtMagic=1.25, DmgTakenPhys=0.9, DmgTakenTech=0.9, DmgTakenMagic=0.9, ->s76498 | `(at) Warrior - Overdrive - Levian Bay Adventure` | derived |
| Enslaved Winds | 76496 | TD14144+1 (circle r5; circle r2) | cast 7s | dmg magic 2.5, npc delay 2000ms, Knockback | `Enslaved Winds - Base - Augmented Vulcarrion - Levian Bay Adventure` | derived |
| Detonate | 76498 |   |  | dmg tech 2 | `(at) Warrior - Detonate - Levian Bay Adventure` | derived |
| Enslaved Winds | 76499 | TD14146 (circle r2) |  | dmg magic DoT 2.5 | `Enslaved Winds - Dmg - Vulcarrion - Levian Bay Adventure` | derived |
| Whiplash | 76501 | TD2071 (cone 6.5l 90deg) |  | ->s76502, ->s39162, ->s76503 | `(at) Stalker - Whiplash (base) - Levian Bay Adventure` | derived |
| Whiplash | 76502 | TD2077 (cone 6.5l 90deg) |  | dmg phys 5.23 | `(at) Stalker - Whiplash (damage 1) - Levian Bay Adventure` | derived |
| Whiplash | 76503 | TD2080 (cone 6.5l 90deg) |  | dmg phys 5.23 | `(at) Stalker - Whiplash (damage 2) - Levian Bay Adventure` | derived |
| Nano Field | 76504 | TD2087+1 (circle r8 x2) | cast 5s | ->s76506, ->s76511 | `(at) Stalker - Nano Field (base) - Levian Bay Adventure` | derived |
| Nano Field | 76506 | TD2087+1 (circle r8 x2) | cd 0.25s | ->s76507, prop163=1.08, ->s76508, ->s76510 | `(at) Stalker - Nano Field 1 (base) - Levian Bay Adventure` | derived |
| Nano Field | 76507 | TD2088 (circle r8) |  | ->s76514 | `(at) Stalker - Nano Field (field) - Levian Bay Adventure` | derived |
| Guard | 76508 |   |  | DmgTakenPhys=0.79, DmgTakenTech=0.79, DmgTakenMagic=0.79 | `(at) Stalker - Guard - Levian Bay Adventure` | derived |
| Nano Field | 76510 |   |  |  | `(at) Stalker - Nano Field (Fluff GCD) - Levian Bay Adventure` | derived |
| Nano Field | 76511 |   |  | ->s76512, ->s76508, ->s76510 | `(at) Stalker - Nano Field 2 (base) - Levian Bay Adventure` | derived |
| Nano Field | 76512 | TD2091 (circle r8) |  | ->s76514 | `(at) Stalker - Nano Field 2 (proxy) - Levian Bay Adventure` | derived |
| Nano Field | 76514 |   |  |  | `(at) Stalker - Nano Field (visual) - Levian Bay Adventure` | derived |
| Decimate | 76517 | TD11137+1 (circle r6.5 x2) | cd 5s | dmg phys 11.14, ->s76519, ->s76520 | `(at) Stalker - Decimate (base) - Levian Bay Adventure` | derived |
| Decimate | 76519 |   |  | DmgDealtPhys=0.82, DmgDealtTech=0.82, DmgDealtMagic=0.82 | `(at) Stalker - Decimate (proxy) - Levian Bay Adventure` | derived |
| Decimate | 76520 |   |  | SupportRating=1.25 | `(at) Stalker - Decimate (buff) - Levian Bay Adventure` | derived |
| Decimate | 76521 |   |  |  | `(at) Stalker - Decimate (fluff) - Levian Bay Adventure` | derived |
| Amplification Spike | 76524 | TD2275 (circle r8) | cd 18s | ->s76525 | `(at) Stalker - Amplification Spike (base) - Levian Bay Adventure` | derived |
| Amplification Spike | 76525 | TD2276 (circle r8) | chan 8s | prop105=0.14, prop101=0.14 | `(at) Stalker - Amplification Spike (field) - Levian Bay Adventure` | derived |
| That's All You Got? | 76526 |   |  | proc | `(at) Stalker - TAYG (base) - Levian Bay Adventure` | derived |
| That's All You Got? | 76527 |   |  | DmgTakenPhys=0.9, DmgTakenTech=0.9, DmgTakenMagic=0.9, proc | `(at) Stalker - TAYG (buff) - Levian Bay Adventure` | derived |
| That's All You Got? | 76528 |   |  |  | `(at) Stalker - TAYG (remove) - Levian Bay Adventure` | derived |
| Last Stand | 76529 |   |  |  | `(at) Stalker - Last Stand (base) - Levian Bay Adventure` | derived |
| Last Stand | 76530 |   |  | heal, ->s76531 | `(at) Stalker - Last Stand (heal) - Levian Bay Adventure` | derived |
| Last Stand | 76531 |   |  |  | `(at) Stalker - Last Stand (fluff) - Levian Bay Adventure` | derived |
| Dual Fire | 76538 | TD14155 (cone 27l 25deg) | cast 1.6s | heal, ->s76539, ->s76542 | `(at) Spellslinger - Dual Fire (base) - Levian Bay Adventure` | derived |
| Dual Fire | 76539 | TD14155 (cone 27l 25deg) |  | dmg magic 26.06 | `(at) Spellslinger - Dual Fire (damage) - Levian Bay Adventure` | derived |
| Holy Roller | 76541 |   |  |  | `(at) Spellslinger - Holy Roller (CD) - Levian Bay Adventure` | derived |
| Holy Roller | 76542 |   |  | SupportRating=1.01 | `(at) Spellslinger - Holy Roller (base) - Levian Bay Adventure` | derived |
| Spatial Shift | 76543 |   | cd 35s | PositionSwitch, ->s76544 | `(at) Spellslinger - Spatial Shift (base) - Levian Bay Adventure` | derived |
| Spatial Shift | 76544 |   |  | Disorient 6s | `(at) Spellslinger - Spatial Shift (disorient) - Levian Bay Adventure` | derived |
| Healing Torrent | 76546 | TD2055+1 (rect 4.5w x 34l x2) | cast 1.3s, cd 3s | heal, ->s76542, ->s76547 | `(at) Spellslinger - Healing Torrent (base) - Levian Bay Adventure` | derived |
| Healing Torrent | 76547 |   |  | absorb | `(at) Spellslinger - Healing Torrent (shield) - Levian Bay Adventure` | derived |
| Flash Freeze | 76556 | TD137+1 (circle r5 x2) | cd 30s | dmg magic 16.59, ->s76557 | `(at) Spellslinger - Flash Freeze (base) - Levian Bay Adventure` | derived |
| Flash Freeze | 76557 |   |  | Root 4s | `(at) Spellslinger - Flash Freeze (root) - Levian Bay Adventure` | derived |
| Frost Armor | 76558 |   |  | proc | `(at) Spellslinger - Frost Armor (base) - Levian Bay Adventure` | derived |
| Frost Armor | 76559 |   |  | Snare 3s | `(at) Spellslinger - Frost Armor (snare) - Levian Bay Adventure` | derived |
| Spell Surge | 76560 |   | cd 30s | AssaultRating=1.09, SupportRating=1.09, ->s76561 | `(at) Spellslinger - Spell Surge (base) - Levian Bay Adventure` | derived |
| Healing Aura | 76561 | TD2400 (circle r30) |  | heal | `(at) Spellslinger - Spell Surge (aura) - Levian Bay Adventure` | derived |
| Soothe | 76602 | TD155 (rect 4.5w x 29l) | cast 2.5s, cd 5s | ->s76603 | `(at) Esper - Soothe - Levian Bay Adventure` | derived |
| Soothe | 76603 | TD162+1 (rect 4.5w x 29l x2) | cd 5s | heal | `(at) Esper - Soothe - Heal (proxy 1) - Levian Bay Adventure` | derived |
| Soothe | 76604 | TD162+1 (rect 4.5w x 29l x2) | cd 5s | heal | `(at) Esper - Soothe - Heal (proxy 2) - Levian Bay Adventure` | derived |
| Soothe | 76605 | TD162+1 (rect 4.5w x 29l x2) | cd 5s | heal | `(at) Esper - Soothe - Heal (proxy 3) - Levian Bay Adventure` | derived |
| Telekinetic Strike | 76606 | TD133+2 (rect 3w x 29l x3) | cast 1.25s | dmg magic 18 | `(at) Esper - Telekinetic Strike - Levian Bay Adventure` | derived |
| Reverie | 76607 | TD195+2 (circle r25 x3) | cast 1.5s, cd 20s | ->s76608 | `(at) Esper - Reverie (base) - Levian Bay Adventure` | derived |
| Reverie | 76608 | TD1221 (circle r25) |  | heal | `(at) Esper - Reverie (proxy 1) - Levian Bay Adventure` | derived |
| Reverie | 76609 | TD1221 (circle r25) |  | heal | `(at) Esper - Reverie (proxy 2) - Levian Bay Adventure` | derived |
| Reverie | 76610 | TD1221 (circle r25) |  | heal | `(at) Esper - Reverie (proxy 3) - Levian Bay Adventure` | derived |
| Reverie | 76611 | TD1221 (circle r25) |  | heal | `(at) Esper - Reverie (proxy 4) - Levian Bay Adventure` | derived |
| Reverie | 76612 | TD1221 (circle r25) |  | heal | `(at) Esper - Reverie (proxy 5) - Levian Bay Adventure` | derived |
| Projected Spirit | 76613 | TD11012+1 (rect 3w x 19l x2) | cd 30s | ->s76615, forced move, ->s37052 | `(at) Esper - Projected Spirit (base) - Levian Bay Adventure` | derived |
| Projected Spirit | 76614 | TD1293+4 (rect 3w x 5l x4; rect 3w x 19l) |  | ->s76615 | `(at) Esper - Projected Spirit (line proxy) - Levian Bay Adventure` | derived |
| Projected Spirit | 76615 |   |  | heal | `(at) Esper - Projected Spirit (heal) - Levian Bay Adventure` | derived |
| Companion | 76616 |   | cd 3s | summon c44245 | `(at) Esper - Companion - Levian Bay Adventure` | derived |
| Companion | 76617 |   |  | proc | `(at) Esper - Companion (base) - Levian Bay Adventure` | derived |
| Phantasmal Armor | 76618 | TD1103+1 (circle r35 x2) | cd 45s | absorb, interrupt armor | `(at) Esper - Phantasmal Armor - Levian Bay Adventure` | derived |
| Malverine's Guile | 76622 |   |  |  | `Malverine's Guile - Augmented Malverine - Levian Bay Adventure` | derived |
| Dual Shock | 76623 | TD3358 (cone 15l 50deg) | cd 10s | ->s76625, ->s76624 | `(at) Medic - Dual Shock (base) - Levian Bay Adventure` | derived |
| Dual Shock | 76624 | TD3358 (cone 15l 50deg) |  | heal | `(at) Medic - Dual Shock (heal) - Levian Bay Adventure` | derived |
| Dual Shock | 76625 | TD2933 (cone 15l 50deg) |  | dmg tech 25.52 | `(at) Medic - Dual Shock (damage) - Levian Bay Adventure` | derived |
| Shield Surge | 76626 | TD523+1 (rect 6w x 14l x2) | cast 1.5s | ->s76627, ->s76628, ->s60685 | `(at) Medic - Shield Surge (base) - Levian Bay Adventure` | derived |
| Shield Surge | 76627 | TD2343 (rect 6w x 14l) |  | dmg tech 29.11 | `(at) Medic - Shield Surge (damage) - Levian Bay Adventure` | derived |
| Shield Surge | 76628 | TD2343 (rect 6w x 14l) |  | ->s76629 | `(at) Medic - Shield Surge (shield) - Levian Bay Adventure` | derived |
| Shield Surge | 76629 |   |  | prop175=0.25 | `(at) Medic - Shield Surge (buff) - Levian Bay Adventure` | derived |
| Field Probes | 76630 | TD2897 (square 14w x 14l) | cd 25s | ->s76631, ->s76632 | `(at) Medic - Field Probes (base) - Levian Bay Adventure` | derived |
| Field Probes | 76631 | TD2899 (square 14w x 14l) |  | prop163=1.28, prop162=0.06, DmgDealtTech=0.06, proc | `(at) Medic - Field Probes (ben field) - Levian Bay Adventure` | derived |
| Field Probes | 76632 | TD2900 (square 14w x 14l) |  | dmg tech DoT 0.05, prop163=0.67, proc | `(at) Medic - Field Probes (det field) - Levian Bay Adventure` | derived |
| Field Probes | 76633 |   |  | dmg tech 0.2 | `(at) Medic - Field Probes (damage) - Levian Bay Adventure` | derived |
| Dematerialize | 76636 | TD2784 (rect 6w x 14l) | cd 8s | ->s76637 | `(at) Medic - Dematerialize (base) - Levian Bay Adventure` | derived |
| Dematerialize | 76637 |   |  | dmg tech 6.78 | `(at) Medic - Dematerialize (damage) - Levian Bay Adventure` | derived |
| Empowering Aura | 76640 | TD8978 (circle r10) |  | prop102=0.06 | `(at) Medic - Empowering Aura - Levian Bay Adventure` | derived |
| Scalpel! Forceps! | 76641 |   |  | proc | `(at) Medic - Scalpel! Forceps! (base) - Levian Bay Adventure` | derived |
| Scalpel! | 76642 |   |  | AssaultRating=1.03 | `(at) Medic - Scalpel! Forceps! (buff) - Levian Bay Adventure` | derived |
| Forceps! | 76643 |   |  | SupportRating=1.03 | `(at) Medic - Scalpel! Forceps! (buff) - Levian Bay Adventure` | derived |
| Pulse Blast | 76645 | TD212+5 (cone 29l 10deg x2; cone 18l 30deg x2; cone 13l 60deg x2) | cast 1.25s | MoveSpeed=0.75, ->s76646 | `(at) Engineer - Pulse Blast (base) - Levian Bay Adventure` | derived |
| Pulse Blast | 76646 | TD213+2 (cone 29l 10deg; cone 18l 30deg; cone 13l 60deg) |  | dmg phys 11.07/9.18/7.42 | `(at) Engineer - Pulse Blast (damage) - Levian Bay Adventure` | derived |
| Electrocute | 76647 | TD2799+1 (rect 2.5w x 24l x2) | chan 3s | dmg tech 7.3, ->s76648, MoveSpeed=0.75 | `(at) Engineer - Electrocute (base) - Levian Bay Adventure` | derived |
| Electrocute | 76648 |   |  | DmgDealtTech=0.03 | `(at) Engineer - Electrocute (proxy) - Levian Bay Adventure` | derived |
| Bio Shell | 76651 | TD2823+2 (rect 3w x 24l x2; circle r6) | cast 1.9s, cd 10s | ->s76652 | `(at) Engineer - Bio Shell (base) - Levian Bay Adventure` | derived |
| Bio Shell | 76652 |   |  | dmg phys 19.1, ->s76653 | `(at) Engineer - Bio Shell (aoe) - Levian Bay Adventure` | derived |
| Bio Shell | 76653 |   |  | prop145=-0.7 | `(at) Engineer - Bio Shell (debuff) - Levian Bay Adventure` | derived |
| Obstruct Vision | 76654 | TD7038+1 (circle r10 x2) | cd 30s | dmg phys 9.9, ->s76655 | `(at) Engineer - Obstruct Vision (base) - Levian Bay Adventure` | derived |
| Obstruct Vision | 76655 |   |  | Blind 3.75s | `(at) Engineer - Obstruct Vision (proxy) - Levian Bay Adventure` | derived |
| Shrapnel Rounds | 76656 |   |  | proc | `(at) Engineer - Shrapnel Rounds (base) - Levian Bay Adventure` | derived |
| Shrapnel Rounds | 76657 |   |  | dmg tech DoT 0.13 | `(at) Engineer - Shrapnel Rounds (damage) - Levian Bay Adventure` | derived |
| Zap | 76658 | TD2836+1 (rect 3.5w x 24l x2) | cd 25s | dmg phys 9.08, Stun 3s | `(at) Engineer - Zap - Levian Bay Adventure` | derived |
| Unstable Anomaly | 76660 | TD1531+2 (rect 3w x 29l x2; circle r8) | cd 10s | ->s76661 | `(at) Engineer - Unstable Anomaly (base) - Levian Bay Adventure` | derived |
| Unstable Anomaly | 76661 |   |  | dmg tech 11.68, ->s76662, ->s76663 | `(at) Engineer - Unstable Anomaly (proxy) - Levian Bay Adventure` | derived |
| Unstable Anomaly | 76662 |   |  | prop163=0.7 | `(at) Engineer - Unstable Anomaly (debuff) - Levian Bay Adventure` | derived |
| Unstable Anomaly | 76663 |   |  |  | `(at) Engineer - Unstable Anomaly (shield) - Levian Bay Adventure` | derived |
| Cruisin' for a Bruisin' | 76665 |   |  | proc | `(at) Engineer - Cruisin' for a Bruisin' (base) - Levian Bay Adventure` | derived |
| Cruisin' for a Bruisin' | 76666 |   |  | prop102=0.2 | `(at) Engineer - Cruisin' for a Bruisin' (proxy) - Levian Bay Adventure` | derived |
| Harmful Hits | 76667 |   |  | proc | `(at) Engineer - Harmful Hits (base) - Levian Bay Adventure` | derived |
| Harmful Hits | 76668 |   |  | prop102=0.09 | `(at) Engineer - Harmful Hits (proxy) - Levian Bay Adventure` | derived |
| Quick Draw | 76676 | TD3693 (cone 27l 15deg) | cast 1s, chan 1s | ->s76678, ->s76679, ->s76681 | `(at) Spellslinger - Quick Draw (base) - Levian Bay Adventure` | derived |
| Quick Draw | 76678 | TD3694 (cone 27l 15deg) |  | dmg phys 5.5, ->s76683 | `(at) Spellslinger - Quick Draw (right) - Levian Bay Adventure` | derived |
| Quick Draw | 76679 | TD3694 (cone 27l 15deg) |  | dmg phys 5.5, ->s76683 | `(at) Spellslinger - Quick Draw (left) - Levian Bay Adventure` | derived |
| Entering | 76680 |   | cast 4s | teleport WL48412 | `Entering - Entrance to Sublevel Theta - Levian Bay Adventure` | derived |
| Quick Draw | 76681 |   |  |  | `(at) Spellslinger - Quick Draw (fluff) - Levian Bay Adventure` | derived |
| Exiting | 76682 |   | cast 4s |  | `Exiting - Exit to Star-Comm Station - Levian Bay Adventure` | derived |
| Quick Draw | 76683 |   |  | MoveSpeed=0.2 | `(at) Spellslinger - Quick Draw (buff) - Levian Bay Adventure` | derived |
| Ignite | 76684 | TD7117 (rect 3w x 34l) | cast 1.5s | ->s76685, ->s76686 | `(at) Spellslinger - Ignite (base) - Levian Bay Adventure` | derived |
| Ignite | 76685 | TD7117+1 (rect 3w x 34l x2) |  | dmg magic DoT 2.47, ->s76688 | `(at) Spellslinger - Ignite (normal) - Levian Bay Adventure` | derived |
| Ignite | 76686 | TD7119+1 (rect 3w x 34l x2) | cast 1s | dmg magic DoT 5.29, ->s76687 | `(at) Spellslinger - Ignite (surge) - Levian Bay Adventure` | derived |
| Ignite | 76687 |   |  | dmg magic 26.01 | `(at) Spellslinger - Ignite (surge final) - Levian Bay Adventure` | derived |
| Ignite | 76688 |   |  | dmg magic 12.18 | `(at) Spellslinger - Ignite (norm final) - Levian Bay Adventure` | derived |
| Wild Barrage | 76690 |   |  | ->s76692, ->s76693 | `(at) Spellslinger - Wild Barrage (base) - Levian Bay Adventure` | derived |
| Wild Barrage | 76692 | TD205+1 (cone 27l 20deg x2) | chan 2.5s, cd 14s | ->s76694 | `(at) Spellslinger - Wild Barrage (norm) - Levian Bay Adventure` | derived |
| Wild Barrage | 76693 | TD205+1 (cone 27l 20deg x2) | chan 2.5s, cd 14s | ->s76695 | `(at) Spellslinger - Wild Barrage (surge) - Levian Bay Adventure` | derived |
| Wild Barrage | 76694 | TD205 (cone 27l 20deg) |  | dmg phys 5.93 | `(at) Spellslinger - Wild Barrage (norm dmg) - Levian Bay Adventure` | derived |
| Wild Barrage | 76695 | TD205 (cone 27l 20deg) |  | dmg phys 7.75 | `(at) Spellslinger - Wild Barrage (surge dmg) - Levian Bay Adventure` | derived |
| Trigger Fingers | 76696 |   |  | proc | `(at) Spellslinger - Trigger Fingers (base) - Levian Bay Adventure` | derived |
| Trigger Fingers | 76697 |   |  |  | `(at) Spellslinger - Trigger Fingers (proxy) - Levian Bay Adventure` | derived |
| Surge Damage | 76698 |   |  | proc | `(at) Spellslinger - Surge Damage (base) - Levian Bay Adventure` | derived |
| Surge Damage | 76699 |   |  | DmgDealtPhys=1.1, DmgDealtTech=1.1, DmgDealtMagic=1.1 | `(at) Spellslinger - Surge Damage (proxy) - Levian Bay Adventure` | derived |
| Flame Armor | 76704 |   |  | proc | `(at) Spellslinger - Flame Armor (base) - Levian Bay Adventure` | derived |
| Flame Armor | 76705 |   |  | dmg magic 0.12 | `(at) Spellslinger - Flame Armor (proc) - Levian Bay Adventure` | derived |
| Penetrating Rounds | 76706 |   |  | proc | `(at) Spellslinger - Penetrating Rounds (base) - Levian Bay Adventure` | derived |
| Penetrating Rounds | 76707 |   |  | prop42=0.9 | `(at) Spellslinger - Penetrating Rounds (proc) - Levian Bay Adventure` | derived |
| Charged Shot | 76708 |   |  | ->s76709, ->s76710 | `(at) Spellslinger - Charged Shot (base) - Levian Bay Adventure` | derived |
| Charged Shot | 76709 |   | cd 10s | ->s76711 | `(at) Spellslinger - Charged Shot (normal) - Levian Bay Adventure` | derived |
| Charged Shot | 76710 |   | cd 10s | ->s76714 | `(at) Spellslinger - Charged Shot (surge) - Levian Bay Adventure` | derived |
| Charged Shot | 76711 | TD14190 (rect 2.5w x 34l) | cast 0.5s | dmg magic 11.95 | `(at) Spellslinger - Charged Shot (norm 1) - Levian Bay Adventure` | derived |
| Charged Shot | 76712 | TD14190 (rect 2.5w x 34l) | cast 1.5s | dmg magic 14.96 | `(at) Spellslinger - Charged Shot (norm 2) - Levian Bay Adventure` | derived |
| Charged Shot | 76713 | TD14190 (rect 2.5w x 34l) | cast 2.5s | dmg magic 29.9 | `(at) Spellslinger - Charged Shot (norm 3) - Levian Bay Adventure` | derived |
| Charged Shot | 76714 | TD14190 (rect 2.5w x 34l) | cast 0.5s | dmg magic 14.96, ->s61304 | `(at) Spellslinger - Charged Shot (surge 1) - Levian Bay Adventure` | derived |
| Charged Shot | 76715 | TD14190 (rect 2.5w x 34l) | cast 1s | dmg magic 29.9, ->s61305 | `(at) Spellslinger - Charged Shot (surge 2) - Levian Bay Adventure` | derived |
| Charged Shot | 76716 | TD14190 (rect 2.5w x 34l) | cast 1.5s | dmg magic 59.78, ->s61307 | `(at) Spellslinger - Charged Shot (surge 3) - Levian Bay Adventure` | derived |
| Assassinate | 76717 | TD6970 (rect 2.5w x 34l) |  | dmg phys 55.17/29.18/55.17, ->s70180 | `(at) Spellslinger - Assassinate - Levian Bay Adventure` | derived |
| Activate | 77386 |   |  |  | `Teleporter Activate - Setpiece 3 - Levian Bay Adventure` | derived |
| Exposed Weakness | 77704 | TD2435 (circle r10) |  | MoveSpeed=0.75 | `Exposed Weakness - Interactable - Levian Bay Adventure` | derived |
| Falling Rock | 77753 |   | cast 0.5s, chan 3.2s | ->s79770 | `Falling Rock - Hazard - Levian Bay Adventure - Base` | derived |
| Eldan Aggression Attractor | 77760 |   |  | Taunt 12s, Snare 12s | `Eldan Aggression Attractor - Inactive Construct - Levian Bay Adventure` | derived |
| Armor Shred | 77788 |   |  | proc | `(at) Warrior - Armor Shred - Levian Bay Adventure` | derived |
| Armor Shred | 77789 |   |  | prop26=0.91, prop27=0.91, prop28=0.91 | `(at) Warrior - Armor Shred (res debuff) - Levian Bay Adventure` | derived |
| Laceration | 77792 |   |  | proc | `(at) Warrior - Laceration - Levian Bay Adventure` | derived |
| Laceration | 77793 |   |  | dmg phys DoT 0.15 | `(at) Warrior - Laceration (DoT) - Levian Bay Adventure` | derived |
| Disable | 77819 |   |  |  | `Disable Security - Hazard Room - Levian Bay Adventure` | derived |
| Augmented Side Effects | 77844 |   |  | AssaultRating=1.05, scale | `Augmented Side Effects - Levian Bay Adventure` | derived |
| Shred | 77933 | TD136 (cone 6.5l 90deg) | cast 0.5s | ->s77935, ->s77940 | `(at) Stalker - Shred (base) - Levian Bay Adventure` | derived |
| Shred | 77935 | TD193 (cone 6.5l 90deg) |  | dmg phys 4.22/4.22/4.22/4.22 | `(at) Stalker - Shred (dmg 1) - Levian Bay Adventure` | derived |
| Shred | 77940 | TD193 (cone 6.5l 90deg) |  | dmg phys 4.22/4.22/4.22/4.22 | `(at) Stalker - Shred (dmg 2) - Levian Bay Adventure` | derived |
| Collapse | 77946 | TD2176 (circle r10) | cd 25s | Pull, ->s77947, Root 1.5s, Snare 5s | `(at) Stalker - Collapse (base) - Levian Bay Adventure` | derived |
| Collapse | 77947 | TD2607 (circle r10) |  | dmg phys 19.47 | `(at) Stalker - Collapse (slam) - Levian Bay Adventure` | derived |
| Neutralize | 77949 | TD1958+1 (circle r6.5 x2) |  | dmg tech 26.77/26.77, ->s77951, ->s77952 | `(at) Stalker - Neutralize (base) - Levian Bay Adventure` | derived |
| Neutralize | 77951 |   |  |  | `(at) Stalker - Neutralize (fluff) - Levian Bay Adventure` | derived |
| Neutralize Mark | 77952 |   |  | dmg tech 25 | `(at) Stalker - Neutralize (fluff dmg) - Levian Bay Adventure` | derived |
| Ruin | 77953 | TD1958+1 (circle r6.5 x2) | cd 6s | dmg tech 7.09, ->s77954, ->s77955 | `(at) Stalker - Ruin - Levian Bay Adventure` | derived |
| Ruin | 77954 |   |  | dmg tech 2.82 | `(at) Stalker - Ruin (dot) - Levian Bay Adventure` | derived |
| Ruin Overload | 77955 |   |  |  | `(at) Stalker - Ruin Overload - Levian Bay Adventure` | derived |
| Bloodthirst | 77956 | TD9455+1 (circle r25 x2) | cd 30s | prop137=0.2, prop138=1.08, prop139=1.08, prop140=1.08 | `(at) Stalker - Bloodthirst Active - Levian Bay Adventure` | derived |
| Bloodthirst | 77957 |   |  | proc | `(at) Stalker - Bloodthirst (base) - Levian Bay Adventure` | derived |
| Fatal Wounds | 77958 |   |  | proc | `(at) Stalker - Fatal Wounds (base) - Levian Bay Adventure` | derived |
| Fatal Wounds | 77959 |   |  | ->s77960 | `(at) Stalker - Fatal Wounds (proc) - Levian Bay Adventure` | derived |
| Fatal Wounds | 77960 |   |  | dmg phys 0.78 | `(at) Stalker - Fatal Wounds (dmg) - Levian Bay Adventure` | derived |
| Onslaught | 77962 |   |  | proc | `(at) Stalker - Onslaught (base) - Levian Bay Adventure` | derived |
| Onslaught | 77963 |   |  | AssaultRating=1.12 | `(at) Stalker - Onslaught (proxy) - Levian Bay Adventure` | derived |
| Onslaught | 77964 |   |  | ->s77963 | `Stalker - Onslaught (proc) - Levian Bay Adventure` | derived |
| Stealth | 77965 |   | cd 30s | forced move | `(at) Stalker - Stealth - Levian Bay Adventure` | derived |
| Impale | 77966 | TD2102 (cone 7l 70deg) |  | ->s77967, ->s77968 | `(at) Stalker - Impale (base) - Levian Bay Adventure` | derived |
| Impale | 77967 |   |  | dmg phys 33.3 | `(at) Stalker - Impale (dmg) - Levian Bay Adventure` | derived |
| Impale | 77968 |   |  | dmg phys 39.7 | `(at) Stalker - Impale (xtra dmg) - Levian Bay Adventure` | derived |
| Stagger | 77971 | TD2188 (cone 8l 90deg) | cd 25s | ->s77972 | `(at) Stalker - Stagger (base) - Levian Bay Adventure` | derived |
| Stagger | 77972 | TD2189 (cone 8l 90deg) |  | ->s77975, Stun 3.3s, Stun 4.7s, ->s70803 | `(at) Stalker - Stagger (normal) - Levian Bay Adventure` | derived |
| Stagger | 77975 |   |  | dmg phys 3 | `(at) Stalker - Stagger (dmg) - Levian Bay Adventure` | derived |
| Brutality Mastery | 77976 |   |  | proc, ->s77977 | `(at) Stalker - Brutality Mastery (base) - Levian Bay Adventure` | derived |
| Assault Mastery | 77977 |   |  | AssaultRating=1.1 | `(at) Stalker - Brutality Mastery (dmg) - Levian Bay Adventure` | derived |
| Possessed | 77990 |   |  | scale, AssaultRating=1.3, SupportRating=1.3 | `Killswitch Calex - Possessed - Levian Bay Adventure` | derived |
| Discharge | 77996 | TD2462 (cone 15l 50deg) | chan 1.25s | dmg tech 0.18, ->s77998, ->s77999, ->s77997 | `(at) Medic - Discharge (ch1) - Levian Bay Adventure` | derived |
| Power Charge | 77997 |   |  |  | `(at) Medic - Discharge / Emission - Levian Bay Adventure` | derived |
| Discharge | 77998 |   |  |  | `(at) Medic - Discharge - Counter - Levian Bay Adventure` | derived |
| Discharge | 77999 |   |  | dmg tech 0.25 | `(at) Medic - Discharge (T4) - Levian Bay Adventure` | derived |
| Fissure | 78000 | TD2859+2 (rect 2w x 14l; rect 6w x 14l; rect 10w x 14l) | cd 15s | ->s78001 | `(at) Medic - Fissure (base) - Levian Bay Adventure` | derived |
| Fissure | 78001 | TD2996+2 (rect 2w x 14l; rect 6w x 14l; rect 10w x 14l) |  | dmg tech 10.51/10.51/10.51, ->s78002 | `(at) Medic - Fissure (proxy) - Levian Bay Adventure` | derived |
| Fissure | 78002 |   |  | prop145=-0.16 | `(at) Medic - Fissure (debuff) - Levian Bay Adventure` | derived |
| Collider | 78004 | TD2892+1 (square 15w x 10.5l x2) |  | dmg tech 13.99/10.6/13.99 | `(at) Medic - Collider (proxy) - Levian Bay Adventure` | derived |
| Collider | 78005 | TD2892+1 (square 15w x 10.5l x2) |  | ->s78004 | `(at) Medic - Collider (base) - Levian Bay Adventure` | derived |
| Atomize | 78006 | TD2888+1 (square 8w x 8l; cone 10.8l 62.5deg) | cd 10s | dmg tech 18.72 | `(at) Medic - Atomize (base) - Levian Bay Adventure` | derived |
| Stay With Me | 78007 |   |  | proc | `(at) Medic - Stay With Me (base) - Levian Bay Adventure` | derived |
| Stay with Me | 78008 |   |  | AssaultRating=1.24 | `(at) Medic - Stay with Me (buff) - Levian Bay Adventure` | derived |
| Stay with Me | 78009 |   |  | AssaultRating=1.24 | `(at) Medic - Stay with Me (remove) - Levian Bay Adventure` | derived |
| Weakness into Strength | 78010 |   |  | proc | `(at) Medic - Weakness Into Strength - Levian Bay Adventure` | derived |
| Clear! | 78011 |   |  |  | `(at) Medic - Atomize (available) - Levian Bay Adventure` | derived |
| Power Hitter | 78027 |   |  | proc | `Levian Bay Adventure - DPS Warrior - Power Hitter` | derived |
| Power Hitter | 78028 |   |  | prop127=0.08 | `Levian Bay Adventure - Power Hitter - Buff` | derived |
| Breaching Strikes | 78029 | TD168 (cone 7l 100deg) | cd 10s | ->s78031, ->s78032, ->s50008 | `(at)Levian Bay Adventure - DPS Warrior 2 -  Breaching Strikes - Base` | derived |
| Breaching Strikes | 78030 |   |  |  | `(at)Levian Bay Adventure - DPS Warrior 2 - Breaching Strikes - Cooldown Reset` | derived |
| Breaching Strikes | 78031 | TD2554 (cone 7l 120deg) |  | dmg phys 13.77 | `(at)Levian Bay Adventure - DPS Warrior 2 - Breaching Strikes - 1st Hit` | derived |
| Breaching Strikes | 78032 | TD2554 (cone 7l 120deg) |  | dmg phys 13.77 | `(at)Levian Bay Adventure - DPS Warrior 2 - Breaching Strikes - 2nd Hit` | derived |
| Slow it Down | 78042 |   |  | proc | `Slow it Down - Levian Bay Adventure - Esper - Proc` | derived |
| Slow it Down | 78043 |   |  | Snare 5s | `Slow it Down - Levian Bay Adventure - Esper - Snare` | derived |
| Restraint | 78047 | TD5123+1 (cone 26l 45deg x2) | cd 35s | ->s78048 | `Levian Bay Adventure - DPS Esper - Restraint - Base` | derived |
| Restraint | 78048 | TD4755 (circle r5) | chan 4s | dmg magic 7.66, Root 3s | `Levian Bay Adventure - DPS Esper - Restraint - Root Proxy` | derived |
| Psychic Frenzy | 78073 | TD9130 (cone 11l 90deg) | cast 1.25s | ->s78074 | `Psychic Frenzy - DPS Esper - Levian Bay Adventure` | derived |
| Psychic Frenzy | 78074 | TD9130 (cone 11l 90deg) |  | ->s78075 | `Psychic Frenzy 2 - DPS Esper - Levian Bay Adventure` | derived |
| Psychic Frenzy | 78075 | TD9130 (cone 11l 90deg) |  |  | `Psychic Frenzy 3 - DPS Esper - Levian Bay Adventure` | derived |
| Bug Zapper | 78093 | TD14077 (circle r5) |  |  | `Bug Zapper (tele) - Hazard - Levian Bay Adventure` | derived |
| Called Out! | 78106 | TD2406 (circle r35) |  | Taunt 6s | `(at) Called Out! - Strategy Aura - Levian Bay Adventure` | derived |
| Eldan Security Beam | 78146 | TD1991 (circle r5) |  | ->s78147 | `Eldan Security Beam - Hazard (base) - Levian Bay Adventure` | derived |
| Eldan Security Beam | 78147 |   |  | dmg tech 0.15/0.05 | `Eldan Security Beam - Hazard (proxy) - Levian Bay Adventure` | derived |
| Recycle Parts | 78249 |   |  |  | `Recycle Parts - Charge 1 - Levian Bay Adventure` | derived |
| Psychotic Infusion | 78255 |   | cast 1.5s | absorb | `Psychotic Infusion - Psycho Tziti - Levian Bay Adventure` | derived |
| Eldan Interface | 78742 |   |  |  | `Eldan Interface - Levian Bay Adventure - Augmented Creature Buff` | derived |
| Logic Shock | 79038 |   | cast 1.5s | dmg tech 1.97, despawn | `Logic Shock - Flavor - Levian Bay Adventure` | derived |
| Too Close | 79082 |   |  |  | `Too Close - Grapple Restriction - Levian Bay Adventure` | derived |
| Expend Target | 79090 |   |  |  | `Expend Target (Inactive Construct) - Flavor - Levian Bay Adventure` | derived |
| Expend Target | 79091 |   |  |  | `Expend Target (Fauna Subjugator) - Flavor - Levian Bay Adventure` | derived |
| Expend Target | 79092 |   |  |  | `Expend Target (Unstable Node) - Flavor - Levian Bay Adventure` | derived |
| Expend Target | 79093 |   |  |  | `Expend Target (Vulnerability Analyzer) - Flavor - Levian Bay Adventure` | derived |
| Expend Target | 79094 |   |  |  | `Expend Target (Security Grid) - Flavor - Levian Bay Adventure` | derived |
| Expend Target | 79095 |   |  |  | `Expend Target (Security Plate) - Flavor - Levian Bay Adventure` | derived |
| Expend Target | 79096 |   |  |  | `Expend Target (Malfunctioning Thumper) - Flavor - Levian Bay Adventure` | derived |
| Expend Target | 79097 |   |  |  | `Expend Target (Teleporter Control Panel) - Flavor - Levian Bay Adventure` | derived |
| Expend Target | 79098 |   |  |  | `Expend Target (Augmented Creature) - Flavor - Levian Bay Adventure` | derived |
| Expend Target | 79099 |   |  |  | `Expend Target (Augmented Boss) - Flavor - Levian Bay Adventure` | derived |
| Augmented Howl | 79131 | TD13841 (circle r50) | cast 3s | AssaultRating=1.75, SupportRating=1.75, prop42=1.75, scale | `Augmented Howl - Malverine - SP1 - Levian Bay Adventure` | derived |
| Psychotic Resolve | 79145 |   |  | absorb, prop38=100, InterruptArmor=-1 | `Psychotic Resolve - Psycho Tziti - Levian Bay Adventure` | derived |
| Logic Aura | 79389 |   |  |  | `Logic Aura - Technopathy (VFX) - Levian Bay Adventure` | derived |
| Fractured Symmetry | 79402 | TD14592 (square 16w x 16l) | cast 0.6s | dmg tech 5, Subdue 12s | `Fractured Symmetry - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Fractured Symmetry | 79405 |   | cast 8.85s | InterruptArmor=-1, npc delay 1000ms | `Fractured Symmetry (Cast) - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Shot | 79450 |   |  | dmg tech 1 | `Shot - Levian Bay Adventure` | derived |
| Slash | 79451 |   |  | dmg phys 1 | `Slash (L2R) - Levian Bay Adventure` | derived |
| Slash | 79452 |   |  | dmg phys 1 | `Slash (R2L) - Levian Bay Adventure` | derived |
| Slice | 79453 |   |  | dmg phys 1 | `Slice (L2R) - Levian Bay Adventure` | derived |
| Slice | 79454 |   |  | dmg phys 1 | `Slice (R2L) - Levian Bay Adventure` | derived |
| Blast | 79455 |   |  | dmg tech 1 | `Blast (R) - Levian Bay Adventure` | derived |
| Blast | 79456 |   |  | dmg tech 1 | `Blast (L) - Levian Bay Adventure` | derived |
| Strike | 79457 |   |  | dmg magic 1 | `Strike - Levian Bay Adventure` | derived |
| Jolt | 79462 |   |  | dmg tech 1 | `Jolt - Levian Bay Adventure` | derived |
| [DNT] Levian Bay Adventure - Intro Music | 79471 |   |  |  | `Levian Bay Adventure - Intro Music` | derived |
| [DNT] Levian Bay Adventure - Race Music - Low Intensity | 79472 |   |  |  | `Levian Bay Adventure - Race Music - Low Intensity` | derived |
| [DNT] Levian Bay Adventure - Race Music - Medium Intensity | 79474 |   |  |  | `Levian Bay Adventure - Race Music - Medium Intensity` | derived |
| [DNT] Levian Bay Adventure - Race Music - High Intensity | 79475 |   |  |  | `Levian Bay Adventure - Race Music - High Intensity` | derived |
| [DNT] Levian Bay Adventure - Final Boss Music | 79476 |   |  |  | `Levian Bay Adventure - Final Boss Music` | derived |
| [DNT] Levian Bay Adventure - Victory Music | 79477 |   |  |  | `Levian Bay Adventure - Victory Music` | derived |
| Grapple | 79641 |   | cd 20s | dmg tech 1.65, forced move, Interrupt 0.05s, MoveSpeed=0 | `Grapple - Tank Warrior - Levian Bay Adventure` | derived |
| Falling Rock | 79770 | TD14494 (circle r8) | cast 0.5s, chan 3.2s | dmg phys 0.3, Knockdown 0.5s | `Falling Rock - Hazard - Levian Bay Adventure - rProxy 1` | derived |
| Falling Rock | 79771 | TD14494 (circle r8) | cast 0.5s, chan 3.2s | dmg phys 0.3, Knockdown 0.5s | `Falling Rock - Hazard - Levian Bay Adventure - rProxy 2` | derived |
| Falling Rock | 79772 | TD14494 (circle r8) | cast 0.5s, chan 3.2s | dmg phys 0.3, Knockdown 0.5s | `Falling Rock - Hazard - Levian Bay Adventure - rProxy 3` | derived |
| Falling Rock | 79773 | TD14494 (circle r8) | cast 0.5s, chan 3.2s | dmg phys 0.3, Knockdown 0.5s | `Falling Rock - Hazard - Levian Bay Adventure - rProxy 4` | derived |

#### Other adventure spells

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Strategy Aura | 78087 | TD2406 (circle r35) |  |  | `Levian Bay Adventure Strategy Aura - Base - Levian Bay Adv` | derived |
| Logic Aura | 79390 |   |  |  | `Logic Aura - Technopathy (VFX) - Levian Bay Adventure` | derived |
| Fractured Symmetry | 79403 | TD14592 (square 16w x 16l) | cast 0.5s | dmg tech 5, Subdue 12s | `Fractured Symmetry - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |
| Fractured Symmetry | 79406 |   | cast 6.75s | InterruptArmor=-1, npc delay 1000ms | `Fractured Symmetry (Cast) - Calidor Antevian - Final Boss - Levian Bay Adventure` | derived |

## Appendix: anchors referenced by the client

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 48409 | (-1766.1, -1050.9, -5999.0) | 180 | 1 | 4643 | QuestDirectionEntry3823: '' |
| 48410 | (-3274.4, -968.4, -5933.6) | 0 | 12 | 4597 | QuestDirectionEntry3828: '' |
| 48411 | (-2702.3, -1067.7, -6011.7) | 93 | 2 | 4601 | QuestDirectionEntry3814: ''; objective 4368: 'Use the Canimid Tunnel to enter Star-Comm Station'; objective 4714: 'Complete the Trial of Cun |
| 48412 | (-1957.8, -1004.2, -6191.8) | -90 | 1 | 4638 | Spell76680.effTeleport.db0 |
| 48413 | (-1764.4, -953.7, -6241.0) | 84 | 1 | 4640 | QuestDirectionEntry3817: '' |
| 48420 | (-2711.8, -1322.6, -5896.0) | 0 | 1 | 4603 | QuestDirectionEntry3820: '' |
| 48619 | (-2710.8, -1326.3, -5932.1) | 0 | 1 | 4603 | QuestDirectionEntry3824: '' |
| 49323 | (-1767.1, -1050.4, -6025.3) | 180 | 1 | 4643 | Spell78140.effTeleport.db0 |
| 49563 | (-1766.5, -1052.7, -5918.8) | 0 | 6 | 4642 | WorldZone4643.worldLocation2IdExit'Security Hub Sigma' |
| 49564 | (-1766.4, -1044.0, -5856.8) | 0 | 6 | 4641 | WorldZone4642.worldLocation2IdExit'Security Hub Sigma' |
| 49565 | (-1723.0, -1045.0, -5819.7) | 0 | 1 | 4641 | WorldZone4641.worldLocation2IdExit'Security Hub Sigma' |
| 49566 | (-2681.9, -1330.4, -6041.6) | 0 | 6 | 4604 | WorldZone4603.worldLocation2IdExit'The Elder Vault' |
| 49567 | (-2712.4, -1327.1, -6150.4) | 0 | 6 | 4607 | WorldZone4604.worldLocation2IdExit'The Elder Vault' |
| 49568 | (-2712.3, -1326.6, -6201.1) | 180 | 1 | 4607 | WorldZone4607.worldLocation2IdExit'The Elder Vault' |
| 49569 | (-2655.5, -1322.3, -5953.9) | 0 | 6 | 4603 | WorldZone4605.worldLocation2IdExit'The Elder Vault' |
| 49570 | (-2769.3, -1322.4, -5954.1) | 0 | 6 | 4603 | WorldZone4606.worldLocation2IdExit'The Elder Vault' |
| 49571 | (-1792.1, -956.1, -6242.6) | 0 | 10 | 4639 | WorldZone4638.worldLocation2IdExit'Sublevel Theta' |
| 49572 | (-1937.0, -1005.6, -6190.7) | 0 | 10 | 4638 | WorldZone4639.worldLocation2IdExit'Sublevel Theta' |
| 49573 | (-1958.1, -1004.7, -6190.3) | -90 | 1 | 4638 | WorldZone4640.worldLocation2IdExit'Sublevel Theta' |
| 49574 | (-1929.3, -1006.0, -6189.6) | 0 | 10 | 4639 | QuestDirectionEntry3815: '' |
| 49575 | (-1786.0, -956.1, -6242.5) | 0 | 10 | 4640 | QuestDirectionEntry3816: '' |
| 49576 | (-2712.2, -1327.1, -6143.2) | 0 | 6 | 4604 | QuestDirectionEntry3818: '' |
| 49577 | (-2681.9, -1330.5, -6029.3) | 0 | 8 | 4604 | QuestDirectionEntry3819: '' |
| 49578 | (-1766.1, -1043.9, -5863.8) | 0 | 6 | 4642 | QuestDirectionEntry3821: '' |
| 49579 | (-1766.6, -1052.7, -5926.3) | 0 | 6 | 4643 | QuestDirectionEntry3822: '' |
| 49580 | (-2711.4, -1326.3, -5913.6) | 0 | 1 | 4603 | QuestDirectionEntry3825: '' |
| 49581 | (-3306.0, -966.9, -5949.8) | 0 | 10 | 4595 | WorldZone4597.worldLocation2IdExit'Stalker's Den' |
| 49582 | (-3300.6, -968.1, -5944.0) | 0 | 10 | 4595 | QuestDirectionEntry3827: '' |
| 49583 | (-3266.3, -968.2, -5931.4) | 63 | 1 | 4593 | QuestDirectionEntry3826: '' |
| 49584 | (-2682.9, -1067.7, -6023.7) | 0 | 1 | 4601 | objective 4365: 'Quickly Locate the Augmented Canimids' |

