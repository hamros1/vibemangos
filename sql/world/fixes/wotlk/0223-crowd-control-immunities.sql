-- What the old world's and Outland's creatures cannot be held, feared or stunned by: TrinityCore's data have none or
-- little of it for most (0, its default), so on 3.3.5a Molten Core's and Black Temple's packs could be feared and stunned.
-- Our 2.4.3 data and CMaNGOS's 3.3.5a data agree on these. Added to what each had: in raids all they have; elsewhere only
-- where TrinityCore's row is empty, and not for those who would gain no more than charm and sleep, which is in doubt.
-- Immunity to interrupts is left out everywhere: Kel'Thuzad's Frostbolt, for one, was meant to be interrupted.
UPDATE creature_def SET mechanic_immune_mask = 16384 WHERE id IN (
    2359, 2592, 2735, 2761, 2762, 2776, 2919, 3917, 4034, 4120, 4499, 4661, 4676, 4978, 6047, 9016, 9377, 9436,
    10756, 10757, 11576, 11577, 11578, 11785, 11786, 12876, 14466, 15212, 17153, 17154, 17155, 17156, 17157, 17158,
    17159, 17160, 18062, 18145, 18181, 18881, 18882, 19653, 20079, 20090, 20498, 20792, 21050, 21059, 21060, 21267,
    21428, 21706, 21707, 21708, 22022, 22115, 22298, 22310, 22313);
UPDATE creature_def SET mechanic_immune_mask = 8389136 WHERE id IN (
    4785, 6932, 14825, 14826, 15547, 15548, 15551, 15978, 15979, 16017, 16018, 16021, 16025, 16029, 16145, 16146,
    16153, 16159, 16165, 16168, 16169, 16244, 16388, 16389, 16406, 16407, 16409, 16411, 16412, 16415, 16424, 16425,
    16426, 16459, 16460, 16525, 16806, 16811, 16813, 16814, 16815, 17660, 18394, 20262);
UPDATE creature_def SET mechanic_immune_mask = 17 WHERE id IN (
    2851, 3305, 3727, 3982, 4421, 7980, 8609, 8610, 8922, 10057, 12577, 15126, 15591, 15743, 15744, 15747, 15748,
    15750, 15751, 15753, 15754, 15806, 15807, 15810, 15812, 15813, 15814, 15815, 15816, 15817, 17765, 19166, 19567,
    19942);
UPDATE creature_def SET mechanic_immune_mask = 617299807 WHERE id IN (
    15690, 15936, 15953, 16061, 16151, 16524, 17968, 18805, 19514, 19516, 19622, 21212, 21213, 22841, 22871, 22887,
    22898, 22917, 22947, 22948, 22949, 22950, 22951, 22952, 23574, 23576, 23577, 23578, 23863, 24850);
UPDATE creature_def SET mechanic_immune_mask = 25090 WHERE id IN (
    575, 2745, 2760, 3417, 4036, 4037, 4038, 5850, 5852, 5893, 5896, 6520, 6521, 7266, 7738, 8281, 9178, 9376, 9878,
    9879, 15209, 17003);
UPDATE creature_def SET mechanic_immune_mask = 1 WHERE id IN (
    11347, 11348, 11352, 11387, 11388, 11389, 11390, 11391, 12458, 12459, 14456, 14750, 14882, 14883, 15042, 15111,
    15502, 15503, 15504, 16176, 21263);
UPDATE creature_def SET mechanic_immune_mask = 4 WHERE id IN (
    16803, 17461, 18678, 19428, 19687, 20042, 21697, 23232, 25744, 25755, 25824, 26338, 26342, 26764, 26822);
UPDATE creature_def SET mechanic_immune_mask = 545472339 WHERE id IN (
    18069, 18399, 18402, 20563, 21218, 21226, 21409, 21410, 21639, 21806, 22939, 22955, 22959, 22965, 23332);
UPDATE creature_def SET mechanic_immune_mask = 2048 WHERE id IN (
    2757, 2829, 5718, 6239, 7046, 7735, 11832, 12258, 13021, 13596, 15423, 15974, 15975, 15977);
UPDATE creature_def SET mechanic_immune_mask = 8535890 WHERE id IN (
    16489, 16529, 17096, 17283, 18431, 19781, 19782, 19783, 20254, 20779, 21181, 21251, 22250, 23398);
UPDATE creature_def SET mechanic_immune_mask = 1088 WHERE id IN (
    2755, 8120, 8156, 10442, 10447, 12475, 12477, 12478, 12479, 15316, 15317, 15756, 21220);
UPDATE creature_def SET mechanic_immune_mask = 2305 WHERE id IN (
    15981, 20031, 20033, 20034, 22876, 22879, 22882, 22945, 23236, 23237, 23318, 23523, 23524);
UPDATE creature_def SET mechanic_immune_mask = 547569663 WHERE id IN (
    22844, 22847, 22873, 22877, 22880, 22884, 22963, 23028, 23030, 23196, 23222, 23239, 23330);
UPDATE creature_def SET mechanic_immune_mask = 545472343 WHERE id IN (
    16540, 16544, 16545, 20216, 20600, 21979, 22093, 22910, 22911, 23018, 23049, 23172);
UPDATE creature_def SET mechanic_immune_mask = 550190935 WHERE id IN (
    24891, 25502, 25509, 25591, 25592, 25593, 25595, 25597, 25599, 25708, 25860, 25864);
UPDATE creature_def SET mechanic_immune_mask = 16 WHERE id IN (
    3197, 3198, 4488, 4663, 6073, 7076, 11885, 13019, 15424, 16241, 16285);
UPDATE creature_def SET mechanic_immune_mask = 5 WHERE id IN (
    12461, 14762, 14763, 14764, 14765, 14772, 14773, 14776, 14777, 17465, 17908);
UPDATE creature_def SET mechanic_immune_mask = 619659263 WHERE id IN (
    17257, 20039, 20041, 20045, 20046, 20049, 20060, 20062, 20063, 20064, 23397);
UPDATE creature_def SET mechanic_immune_mask = 1024 WHERE id IN (
    7012, 11054, 12474, 12476, 15726, 15749, 15962, 17264, 18054);
UPDATE creature_def SET mechanic_immune_mask = 12730195 WHERE id IN (
    18401, 18535, 18536, 19847, 20888, 21501, 22825, 22827, 22828);
UPDATE creature_def SET mechanic_immune_mask = 619397119 WHERE id IN (
    11982, 11988, 12057, 12098, 12118, 12259, 12264, 21964);
UPDATE creature_def SET mechanic_immune_mask = 8388624 WHERE id IN (
    9437, 9438, 9439, 9441, 9442, 9443, 19261);
UPDATE creature_def SET mechanic_immune_mask = 82526199 WHERE id IN (
    11661, 11662, 11664, 11671, 11672, 11673, 12119);
UPDATE creature_def SET mechanic_immune_mask = 8535894 WHERE id IN (
    16488, 16595, 16596, 22275, 22347, 22878, 23436);
UPDATE creature_def SET mechanic_immune_mask = 8601427 WHERE id IN (
    20454, 22826, 23216, 23350, 23390, 23391, 23414);
UPDATE creature_def SET mechanic_immune_mask = 4860161 WHERE id IN (
    25363, 25367, 25368, 25369, 25370, 25371, 25867);
UPDATE creature_def SET mechanic_immune_mask = 2049 WHERE id IN (
    4275, 6907, 9499, 12236, 13601, 15980);
UPDATE creature_def SET mechanic_immune_mask = 1040 WHERE id IN (
    4860, 7011, 7397, 15752, 15759, 20865);
UPDATE creature_def SET mechanic_immune_mask = 8397334 WHERE id IN (
    21268, 21269, 21271, 21272, 21273, 21274);
UPDATE creature_def SET mechanic_immune_mask = 8535922 WHERE id IN (
    5709, 5719, 5720, 5721, 5722);
UPDATE creature_def SET mechanic_immune_mask = 8389137 WHERE id IN (
    8318, 16178, 16193, 16461, 16812);
UPDATE creature_def SET mechanic_immune_mask = 8388625 WHERE id IN (
    9029, 9030, 11663, 16097, 19226);
UPDATE creature_def SET mechanic_immune_mask = 82411510 WHERE id IN (
    11665, 12076, 12099, 12100, 12101);
UPDATE creature_def SET mechanic_immune_mask = 8533586 WHERE id IN (
    19305, 19823, 19940, 22253, 23165);
UPDATE creature_def SET mechanic_immune_mask = 550119683 WHERE id IN (
    25483, 25484, 25485, 25486, 25506);
UPDATE creature_def SET mechanic_immune_mask = 2064 WHERE id IN (
    4422, 15471, 15473, 15527);
UPDATE creature_def SET mechanic_immune_mask = 64 WHERE id IN (
    5763, 20569, 20575, 20578);
UPDATE creature_def SET mechanic_immune_mask = 76234718 WHERE id IN (
    11517, 11518, 11519, 11520);
UPDATE creature_def SET mechanic_immune_mask = 82542582 WHERE id IN (
    11666, 11667, 11668, 12265);
UPDATE creature_def SET mechanic_immune_mask = 13254482 WHERE id IN (
    16408, 16410, 16414, 16526);
UPDATE creature_def SET mechanic_immune_mask = 13254486 WHERE id IN (
    16470, 16473, 16482, 22953);
UPDATE creature_def SET mechanic_immune_mask = 545468947 WHERE id IN (
    17671, 20584, 23188, 23586);
UPDATE creature_def SET mechanic_immune_mask = 8535891 WHERE id IN (
    19191, 19554, 20882, 22357);
UPDATE creature_def SET mechanic_immune_mask = 2309 WHERE id IN (
    20047, 23047, 23147, 23223);
UPDATE creature_def SET mechanic_immune_mask = 12730199 WHERE id IN (
    20866, 22954, 22957, 22962);
UPDATE creature_def SET mechanic_immune_mask = 545341267 WHERE id IN (
    21164, 21168, 21171, 21178);
UPDATE creature_def SET mechanic_immune_mask = 6401 WHERE id IN (
    21229, 21230, 21231, 21232);
UPDATE creature_def SET mechanic_immune_mask = 550189847 WHERE id IN (
    25598, 25772, 25851, 26101);
UPDATE creature_def SET mechanic_immune_mask = 545472371 WHERE id IN (
    5710, 18107, 20182);
UPDATE creature_def SET mechanic_immune_mask = 536870913 WHERE id IN (
    7267, 7797, 14324);
UPDATE creature_def SET mechanic_immune_mask = 10241 WHERE id IN (
    7665, 7666, 7667);
UPDATE creature_def SET mechanic_immune_mask = 3088 WHERE id IN (
    8196, 8197, 8198);
UPDATE creature_def SET mechanic_immune_mask = 3136 WHERE id IN (
    12496, 12498, 16037);
UPDATE creature_def SET mechanic_immune_mask = 65861 WHERE id IN (
    14261, 14263, 14265);
UPDATE creature_def SET mechanic_immune_mask = 8601430 WHERE id IN (
    16179, 16180, 17548);
UPDATE creature_def SET mechanic_immune_mask = 619397115 WHERE id IN (
    16472, 21224, 21227);
UPDATE creature_def SET mechanic_immune_mask = 1034927867 WHERE id IN (
    17839, 21104, 22170);
UPDATE creature_def SET mechanic_immune_mask = 4608 WHERE id IN (
    19204, 20704, 22035);
UPDATE creature_def SET mechanic_immune_mask = 8394323 WHERE id IN (
    19747, 20132, 20138);
UPDATE creature_def SET mechanic_immune_mask = 620707839 WHERE id IN (
    20036, 20037, 23421);
UPDATE creature_def SET mechanic_immune_mask = 618872831 WHERE id IN (
    21221, 21301, 21339);
UPDATE creature_def SET mechanic_immune_mask = 4196609 WHERE id IN (
    22853, 22869, 23339);
UPDATE creature_def SET mechanic_immune_mask = 551763967 WHERE id IN (
    22956, 22964, 23337);
UPDATE creature_def SET mechanic_immune_mask = 9 WHERE id IN (
    23587, 24159, 24225);
UPDATE creature_def SET mechanic_immune_mask = 612581215 WHERE id IN (
    1842, 12126);
UPDATE creature_def SET mechanic_immune_mask = 3584 WHERE id IN (
    2447, 22307);
UPDATE creature_def SET mechanic_immune_mask = 2112 WHERE id IN (
    5775, 7273);
UPDATE creature_def SET mechanic_immune_mask = 1025 WHERE id IN (
    6910, 7291);
UPDATE creature_def SET mechanic_immune_mask = 1089 WHERE id IN (
    7356, 16124);
UPDATE creature_def SET mechanic_immune_mask = 16898 WHERE id IN (
    8909, 8910);
UPDATE creature_def SET mechanic_immune_mask = 76234719 WHERE id IN (
    8983, 10076);
UPDATE creature_def SET mechanic_immune_mask = 82526198 WHERE id IN (
    11658, 11659);
UPDATE creature_def SET mechanic_immune_mask = 545472081 WHERE id IN (
    13959, 22604);
UPDATE creature_def SET mechanic_immune_mask = 617316191 WHERE id IN (
    14503, 24224);
UPDATE creature_def SET mechanic_immune_mask = 3138 WHERE id IN (
    16036, 16297);
UPDATE creature_def SET mechanic_immune_mask = 1026 WHERE id IN (
    16056, 16057);
UPDATE creature_def SET mechanic_immune_mask = 8405520 WHERE id IN (
    16167, 16215);
UPDATE creature_def SET mechanic_immune_mask = 8405524 WHERE id IN (
    16194, 16216);
UPDATE creature_def SET mechanic_immune_mask = 8552279 WHERE id IN (
    16485, 16504);
UPDATE creature_def SET mechanic_immune_mask = 512 WHERE id IN (
    16530, 22883);
UPDATE creature_def SET mechanic_immune_mask = 545461587 WHERE id IN (
    18044, 18154);
UPDATE creature_def SET mechanic_immune_mask = 8601431 WHERE id IN (
    18411, 20555);
UPDATE creature_def SET mechanic_immune_mask = 4194309 WHERE id IN (
    18694, 18696);
UPDATE creature_def SET mechanic_immune_mask = 8533587 WHERE id IN (
    19354, 21506);
UPDATE creature_def SET mechanic_immune_mask = 552550399 WHERE id IN (
    20032, 20040);
UPDATE creature_def SET mechanic_immune_mask = 2308 WHERE id IN (
    20038, 23083);
UPDATE creature_def SET mechanic_immune_mask = 82780159 WHERE id IN (
    20043, 20044);
UPDATE creature_def SET mechanic_immune_mask = 545468951 WHERE id IN (
    20583, 22012);
UPDATE creature_def SET mechanic_immune_mask = 3648 WHERE id IN (
    21325, 23029);
UPDATE creature_def SET mechanic_immune_mask = 612613975 WHERE id IN (
    21698, 22167);
UPDATE creature_def SET mechanic_immune_mask = 614940671 WHERE id IN (
    21965, 21966);
UPDATE creature_def SET mechanic_immune_mask = 545339927 WHERE id IN (
    22398, 22399);
UPDATE creature_def SET mechanic_immune_mask = 3329 WHERE id IN (
    22874, 22885);
UPDATE creature_def SET mechanic_immune_mask = 8599122 WHERE id IN (
    23163, 23267);
UPDATE creature_def SET mechanic_immune_mask = 8458512 WHERE id IN (
    23818, 24504);
UPDATE creature_def SET mechanic_immune_mask = 70227 WHERE id IN (
    24179, 24180);
UPDATE creature_def SET mechanic_immune_mask = 550190931 WHERE id IN (
    25373, 25837);
UPDATE creature_def SET mechanic_immune_mask = 8390672 WHERE id IN (
    36);
UPDATE creature_def SET mechanic_immune_mask = 8192 WHERE id IN (
    114);
UPDATE creature_def SET mechanic_immune_mask = 10256 WHERE id IN (
    2759);
UPDATE creature_def SET mechanic_immune_mask = 3072 WHERE id IN (
    5314);
UPDATE creature_def SET mechanic_immune_mask = 617316350 WHERE id IN (
    5764);
UPDATE creature_def SET mechanic_immune_mask = 65537 WHERE id IN (
    6906);
UPDATE creature_def SET mechanic_immune_mask = 2113 WHERE id IN (
    6908);
UPDATE creature_def SET mechanic_immune_mask = 8200 WHERE id IN (
    7039);
UPDATE creature_def SET mechanic_immune_mask = 11266 WHERE id IN (
    7044);
UPDATE creature_def SET mechanic_immune_mask = 9232 WHERE id IN (
    7396);
UPDATE creature_def SET mechanic_immune_mask = 10240 WHERE id IN (
    7734);
UPDATE creature_def SET mechanic_immune_mask = 13376 WHERE id IN (
    8095);
UPDATE creature_def SET mechanic_immune_mask = 1090 WHERE id IN (
    8905);
UPDATE creature_def SET mechanic_immune_mask = 1098 WHERE id IN (
    8906);
UPDATE creature_def SET mechanic_immune_mask = 8397897 WHERE id IN (
    8907);
UPDATE creature_def SET mechanic_immune_mask = 1096 WHERE id IN (
    8908);
UPDATE creature_def SET mechanic_immune_mask = 25088 WHERE id IN (
    8911);
UPDATE creature_def SET mechanic_immune_mask = 18432 WHERE id IN (
    9017);
UPDATE creature_def SET mechanic_immune_mask = 8552306 WHERE id IN (
    9026);
UPDATE creature_def SET mechanic_immune_mask = 8389648 WHERE id IN (
    9032);
UPDATE creature_def SET mechanic_immune_mask = 8454161 WHERE id IN (
    9476);
UPDATE creature_def SET mechanic_immune_mask = 131152 WHERE id IN (
    10120);
UPDATE creature_def SET mechanic_immune_mask = 5202 WHERE id IN (
    10366);
UPDATE creature_def SET mechanic_immune_mask = 5138 WHERE id IN (
    10371);
UPDATE creature_def SET mechanic_immune_mask = 5714 WHERE id IN (
    10372);
UPDATE creature_def SET mechanic_immune_mask = 82522870 WHERE id IN (
    11669);
UPDATE creature_def SET mechanic_immune_mask = 619413503 WHERE id IN (
    12056);
UPDATE creature_def SET mechanic_immune_mask = 74007072 WHERE id IN (
    12143);
UPDATE creature_def SET mechanic_immune_mask = 5184 WHERE id IN (
    12206);
UPDATE creature_def SET mechanic_immune_mask = 16385 WHERE id IN (
    12339);
UPDATE creature_def SET mechanic_immune_mask = 68673 WHERE id IN (
    12557);
UPDATE creature_def SET mechanic_immune_mask = 16725 WHERE id IN (
    14262);
UPDATE creature_def SET mechanic_immune_mask = 65877 WHERE id IN (
    14264);
UPDATE creature_def SET mechanic_immune_mask = 8195 WHERE id IN (
    14354);
UPDATE creature_def SET mechanic_immune_mask = 16401 WHERE id IN (
    14668);
UPDATE creature_def SET mechanic_immune_mask = 10257 WHERE id IN (
    14720);
UPDATE creature_def SET mechanic_immune_mask = 617299835 WHERE id IN (
    14834);
UPDATE creature_def SET mechanic_immune_mask = 617316187 WHERE id IN (
    15340);
UPDATE creature_def SET mechanic_immune_mask = 617299967 WHERE id IN (
    15689);
UPDATE creature_def SET mechanic_immune_mask = 19 WHERE id IN (
    15758);
UPDATE creature_def SET mechanic_immune_mask = 8389202 WHERE id IN (
    16020);
UPDATE creature_def SET mechanic_immune_mask = 8392274 WHERE id IN (
    16022);
UPDATE creature_def SET mechanic_immune_mask = 8388688 WHERE id IN (
    16024);
UPDATE creature_def SET mechanic_immune_mask = 8392208 WHERE id IN (
    16067);
UPDATE creature_def SET mechanic_immune_mask = 8925714 WHERE id IN (
    16154);
UPDATE creature_def SET mechanic_immune_mask = 8922194 WHERE id IN (
    16156);
UPDATE creature_def SET mechanic_immune_mask = 9217 WHERE id IN (
    16157);
UPDATE creature_def SET mechanic_immune_mask = 9283 WHERE id IN (
    16158);
UPDATE creature_def SET mechanic_immune_mask = 8389140 WHERE id IN (
    16163);
UPDATE creature_def SET mechanic_immune_mask = 8408656 WHERE id IN (
    16164);
UPDATE creature_def SET mechanic_immune_mask = 12795734 WHERE id IN (
    16181);
UPDATE creature_def SET mechanic_immune_mask = 2050 WHERE id IN (
    16286);
UPDATE creature_def SET mechanic_immune_mask = 8405008 WHERE id IN (
    16339);
UPDATE creature_def SET mechanic_immune_mask = 65 WHERE id IN (
    16378);
UPDATE creature_def SET mechanic_immune_mask = 8914514 WHERE id IN (
    16447);
UPDATE creature_def SET mechanic_immune_mask = 8397328 WHERE id IN (
    16468);
UPDATE creature_def SET mechanic_immune_mask = 12730198 WHERE id IN (
    16471);
UPDATE creature_def SET mechanic_immune_mask = 12583444 WHERE id IN (
    16481);
UPDATE creature_def SET mechanic_immune_mask = 4864 WHERE id IN (
    16491);
UPDATE creature_def SET mechanic_immune_mask = 2304 WHERE id IN (
    16506);
UPDATE creature_def SET mechanic_immune_mask = 536870912 WHERE id IN (
    16700);
UPDATE creature_def SET mechanic_immune_mask = 8532563 WHERE id IN (
    17000);
UPDATE creature_def SET mechanic_immune_mask = 16896 WHERE id IN (
    17085);
UPDATE creature_def SET mechanic_immune_mask = 617299839 WHERE id IN (
    17225);
UPDATE creature_def SET mechanic_immune_mask = 12726803 WHERE id IN (
    17229);
UPDATE creature_def SET mechanic_immune_mask = 1040171007 WHERE id IN (
    17248);
UPDATE creature_def SET mechanic_immune_mask = 12 WHERE id IN (
    17899);
UPDATE creature_def SET mechanic_immune_mask = 13 WHERE id IN (
    17916);
UPDATE creature_def SET mechanic_immune_mask = 8590930 WHERE id IN (
    18257);
UPDATE creature_def SET mechanic_immune_mask = 8590934 WHERE id IN (
    18290);
UPDATE creature_def SET mechanic_immune_mask = 8601426 WHERE id IN (
    18398);
UPDATE creature_def SET mechanic_immune_mask = 8552274 WHERE id IN (
    18400);
UPDATE creature_def SET mechanic_immune_mask = 8524880 WHERE id IN (
    18647);
UPDATE creature_def SET mechanic_immune_mask = 8468051 WHERE id IN (
    18806);
UPDATE creature_def SET mechanic_immune_mask = 545472337 WHERE id IN (
    18829);
UPDATE creature_def SET mechanic_immune_mask = 8397338 WHERE id IN (
    18856);
UPDATE creature_def SET mechanic_immune_mask = 135168 WHERE id IN (
    18978);
UPDATE creature_def SET mechanic_immune_mask = 553336831 WHERE id IN (
    20035);
UPDATE creature_def SET mechanic_immune_mask = 3337 WHERE id IN (
    20048);
UPDATE creature_def SET mechanic_immune_mask = 553533439 WHERE id IN (
    20050);
UPDATE creature_def SET mechanic_immune_mask = 12599127 WHERE id IN (
    20052);
UPDATE creature_def SET mechanic_immune_mask = 8525394 WHERE id IN (
    20202);
UPDATE creature_def SET mechanic_immune_mask = 545472347 WHERE id IN (
    20284);
UPDATE creature_def SET mechanic_immune_mask = 12582929 WHERE id IN (
    20664);
UPDATE creature_def SET mechanic_immune_mask = 8468054 WHERE id IN (
    20688);
UPDATE creature_def SET mechanic_immune_mask = 3089 WHERE id IN (
    20883);
UPDATE creature_def SET mechanic_immune_mask = 232767487 WHERE id IN (
    20923);
UPDATE creature_def SET mechanic_immune_mask = 232767483 WHERE id IN (
    20993);
UPDATE creature_def SET mechanic_immune_mask = 1040187390 WHERE id IN (
    21032);
UPDATE creature_def SET mechanic_immune_mask = 13123414 WHERE id IN (
    21102);
UPDATE creature_def SET mechanic_immune_mask = 12592725 WHERE id IN (
    21166);
UPDATE creature_def SET mechanic_immune_mask = 137481 WHERE id IN (
    21225);
UPDATE creature_def SET mechanic_immune_mask = 545465939 WHERE id IN (
    21228);
UPDATE creature_def SET mechanic_immune_mask = 8462870 WHERE id IN (
    21270);
UPDATE creature_def SET mechanic_immune_mask = 545472375 WHERE id IN (
    21315);
UPDATE creature_def SET mechanic_immune_mask = 12588631 WHERE id IN (
    21500);
UPDATE creature_def SET mechanic_immune_mask = 65540 WHERE id IN (
    21514);
UPDATE creature_def SET mechanic_immune_mask = 8392016 WHERE id IN (
    21863);
UPDATE creature_def SET mechanic_immune_mask = 545470035 WHERE id IN (
    22006);
UPDATE creature_def SET mechanic_immune_mask = 8601367 WHERE id IN (
    22009);
UPDATE creature_def SET mechanic_immune_mask = 8533590 WHERE id IN (
    22011);
UPDATE creature_def SET mechanic_immune_mask = 8388626 WHERE id IN (
    22038);
UPDATE creature_def SET mechanic_immune_mask = 8598295 WHERE id IN (
    22056);
UPDATE creature_def SET mechanic_immune_mask = 545470039 WHERE id IN (
    22199);
UPDATE creature_def SET mechanic_immune_mask = 516 WHERE id IN (
    22238);
UPDATE creature_def SET mechanic_immune_mask = 545472019 WHERE id IN (
    22274);
UPDATE creature_def SET mechanic_immune_mask = 8532562 WHERE id IN (
    22352);
UPDATE creature_def SET mechanic_immune_mask = 618889051 WHERE id IN (
    22385);
UPDATE creature_def SET mechanic_immune_mask = 8410710 WHERE id IN (
    22848);
UPDATE creature_def SET mechanic_immune_mask = 77754367 WHERE id IN (
    22849);
UPDATE creature_def SET mechanic_immune_mask = 619069439 WHERE id IN (
    22855);
UPDATE creature_def SET mechanic_immune_mask = 7495 WHERE id IN (
    22875);
UPDATE creature_def SET mechanic_immune_mask = 751026011 WHERE id IN (
    22930);
UPDATE creature_def SET mechanic_immune_mask = 547569659 WHERE id IN (
    22960);
UPDATE creature_def SET mechanic_immune_mask = 8469266 WHERE id IN (
    23122);
UPDATE creature_def SET mechanic_immune_mask = 9057874 WHERE id IN (
    23162);
UPDATE creature_def SET mechanic_immune_mask = 8388881 WHERE id IN (
    23235);
UPDATE creature_def SET mechanic_immune_mask = 8599123 WHERE id IN (
    23249);
UPDATE creature_def SET mechanic_immune_mask = 12729175 WHERE id IN (
    23375);
UPDATE creature_def SET mechanic_immune_mask = 619675647 WHERE id IN (
    23394);
UPDATE creature_def SET mechanic_immune_mask = 552288255 WHERE id IN (
    23399);
UPDATE creature_def SET mechanic_immune_mask = 543440175 WHERE id IN (
    23400);
UPDATE creature_def SET mechanic_immune_mask = 8913680 WHERE id IN (
    23401);
UPDATE creature_def SET mechanic_immune_mask = 543436071 WHERE id IN (
    23402);
UPDATE creature_def SET mechanic_immune_mask = 543440167 WHERE id IN (
    23403);
UPDATE creature_def SET mechanic_immune_mask = 12587540 WHERE id IN (
    23498);
UPDATE creature_def SET mechanic_immune_mask = 608838983 WHERE id IN (
    23580);
UPDATE creature_def SET mechanic_immune_mask = 885471103 WHERE id IN (
    23597);
UPDATE creature_def SET mechanic_immune_mask = 8535830 WHERE id IN (
    23694);
UPDATE creature_def SET mechanic_immune_mask = 545470299 WHERE id IN (
    23774);
UPDATE creature_def SET mechanic_immune_mask = 545330007 WHERE id IN (
    23872);
UPDATE creature_def SET mechanic_immune_mask = 8467796 WHERE id IN (
    24047);
UPDATE creature_def SET mechanic_immune_mask = 8394064 WHERE id IN (
    24059);
UPDATE creature_def SET mechanic_immune_mask = 545339219 WHERE id IN (
    24065);
UPDATE creature_def SET mechanic_immune_mask = 1560281086 WHERE id IN (
    24175);
UPDATE creature_def SET mechanic_immune_mask = 1029 WHERE id IN (
    24217);
UPDATE creature_def SET mechanic_immune_mask = 885473279 WHERE id IN (
    24374);
UPDATE creature_def SET mechanic_immune_mask = 73044 WHERE id IN (
    24530);
UPDATE creature_def SET mechanic_immune_mask = 545472475 WHERE id IN (
    24549);
UPDATE creature_def SET mechanic_immune_mask = 550189911 WHERE id IN (
    24674);
UPDATE creature_def SET mechanic_immune_mask = 7680 WHERE id IN (
    24745);
UPDATE creature_def SET mechanic_immune_mask = 131072 WHERE id IN (
    25040);
UPDATE creature_def SET mechanic_immune_mask = 617299803 WHERE id IN (
    25372);
UPDATE creature_def SET mechanic_immune_mask = 550207327 WHERE id IN (
    25507);
UPDATE creature_def SET mechanic_immune_mask = 550207319 WHERE id IN (
    25508);
UPDATE creature_def SET mechanic_immune_mask = 550188631 WHERE id IN (
    25588);
UPDATE creature_def SET mechanic_immune_mask = 545470803 WHERE id IN (
    28126);
