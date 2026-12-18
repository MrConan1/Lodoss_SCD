# Original_Files

Put the **untouched Japanese files** from the *Record of Lodoss War* (Sega CD, Japan) disc here,
copied straight from the disc's data track (ISO 9660 file system) with the names below.
The build only reads these files and never changes them.

Every file must be the original. The build checks this as it goes: each `.X` text record carries a
checksum in its CSV, and every patch to `MSTART.BIN`/`SSTART.BIN` first compares the bytes it replaces.
A wrong file stops the build with an error. The MD5 values below let you check a file in advance;
on Windows run `certutil -hashfile <file> MD5`.

## Summary

| Location | Files | Used by build step | Required |
|---|---|---|---|
| `Original_Files\` | `MSTART.BIN`, `SSTART.BIN` | 1: printer, status screen, menus | yes |
| `Original_Files\X\` | 121 `.X` overlays | 2-4: dialogue, menus, names | yes |
| `Original_Files\SY\` | 57 `.SY` map labels | 5: map labels | yes |
| `Original_Files\AV\` | 14 `.AV` movies (+2 optional) | 6: movie subtitles | for subtitled movies |
| `Original_Files\` | `PLAY.TSK` | 7: opening credit screens | for the credits |
| `Original_Files\` | `START.BG` | 8: title screen text | for the title screen |
| `Original_Files\` | `1216.FNT` | none (reference only; the build makes a new one) | no |

A missing `X\`, `SY\`, `MSTART.BIN` or `SSTART.BIN` stops the build. A missing movie, `PLAY.TSK` or
`START.BG` gives a warning and that output is skipped.

## Top level: `Original_Files\`

`1216.FNT` is optional: the build creates the new font file from `Translation\font` and the printer code, so the original is only kept for reference.

| File | Size (bytes) | MD5 |
|---|---:|---|
| `MSTART.BIN` | 39,526 | `a46c96c7c0373f6227b2cc44f498386d` |
| `SSTART.BIN` | 19,350 | `a3cdedc9f42874130caee25f2bba6606` |
| `PLAY.TSK` | 13,331 | `dc54317ba296eec0e93d4f8bb059155a` |
| `START.BG` | 12,124 | `4f1dbd6510d08764ec4df3538b72b781` |
| `1216.FNT` | 76,560 | `b838b37f055fe0f20df356804e49ac02` |

## `Original_Files\X\` (121 files)

One file for each CSV in `Translation\X` (the CSV `NNN.X.csv` needs `X\NNN.X`). These are the compressed files exactly as on the disc.

| File | Size (bytes) | MD5 |
|---|---:|---|
| `000.X` | 12,147 | `09e714d775ba80892a7a16afc6000827` |
| `001.X` | 14,336 | `6cc9f61fb842eca83f68644d31177ec1` |
| `002.X` | 12,954 | `5c24d9870fd1dd35b73bc71060511572` |
| `003.X` | 11,719 | `d3e86ac3bc1cbe96bb5518ea697418cf` |
| `004.X` | 14,276 | `22950f94b1b2e648428a2d56e822ddbb` |
| `005.X` | 12,576 | `a0f3ba83fe802815d2fd9c73db56ed1c` |
| `006.X` | 11,773 | `1317655b172f2089e6856c15f0b1de2a` |
| `007.X` | 11,736 | `770109ac25200345aad711e3a5cf119a` |
| `008.X` | 11,928 | `bbff26360caeb1a11f0d20881043aa5d` |
| `009.X` | 12,381 | `4841fe98adce563e9c9837748696b779` |
| `010.X` | 13,696 | `9d842b70975478775ef4e2b561f26cec` |
| `011.X` | 11,974 | `1ac56c72a7b811c4b64762c89f0feeaf` |
| `012.X` | 13,010 | `e887446665b49980f4b3ffee774cd686` |
| `013.X` | 11,366 | `06a29b272dc8fe4713ce60e91cc640cd` |
| `014.X` | 11,361 | `7dd15c64545224ee929974d7650df026` |
| `015.X` | 11,808 | `1eb9a76d753050f0ac7afa1093da71c3` |
| `016.X` | 13,203 | `aaef75e037f2ab6a57c3e7a471c39f37` |
| `017.X` | 13,046 | `8af5153fb1b2bf3a6c2a62379e8c37c6` |
| `018.X` | 11,409 | `da25544fa8522b4acdeb0a8c355ee8b6` |
| `019.X` | 12,618 | `6f60f41db1c39982aad467fdc6c8cb13` |
| `020.X` | 12,635 | `6a9d2eec443174857d186b587039a4f4` |
| `021.X` | 12,690 | `d1e4829579e881df5a9ca85651ce59e9` |
| `022.X` | 12,387 | `2866bb7f3f6fd543e44b12f79aa93f28` |
| `023.X` | 11,821 | `7b0479bd40a0d16e337cae899263a699` |
| `024.X` | 13,350 | `cbcdea5cbdc69dcad888ce4f241c01ee` |
| `025.X` | 11,985 | `3dcdfe329ebf42d77043a165b118fa88` |
| `026.X` | 12,631 | `4095b3f508c7d798e7042db3f5f4c5d5` |
| `027.X` | 13,135 | `ef33c83f43f29c3a66f5bdb970aa9ff6` |
| `031.X` | 12,265 | `a1e9e6705f5dc05d4e963953ecd9eb49` |
| `032.X` | 11,988 | `ae85c84fe479ca667bddc11835f7da19` |
| `033.X` | 11,991 | `78cd7d89f6893ab87204eca83963954b` |
| `034.X` | 11,938 | `7aa9f3ce9559a6111d15391f45d55475` |
| `035.X` | 11,949 | `920549c08b5b07857ad7e4310d9c787e` |
| `036.X` | 11,895 | `3e2ae81fab62b8248d6397bd8cb7b431` |
| `037.X` | 11,973 | `b0e641f3959faca16665abcc5456975a` |
| `038.X` | 11,991 | `8590229d32062f73f964997eae844fb0` |
| `039.X` | 11,981 | `8a9f67d1d961faf8bf77508e2c06577f` |
| `040.X` | 11,997 | `71ae10653eeab9392c01a9f4ca745de3` |
| `041.X` | 12,003 | `f50dad91821961bc0567d1c62a51b388` |
| `042.X` | 11,944 | `2f9468fa730b1b153536a2d280019922` |
| `043.X` | 11,949 | `04b9d2408f30c87f535ff27cc7266f0f` |
| `044.X` | 11,994 | `4d60f5d766cc4b2d64a9fad64179e122` |
| `045.X` | 12,152 | `edf27bcd7f4abc992a988bd49c5619d3` |
| `046.X` | 12,017 | `d353c10aa4067f0eec262353a45c0fef` |
| `047.X` | 12,167 | `ac988c0f703201439290ff84de06f68d` |
| `048.X` | 11,951 | `10deb1097df50a9464f6dace24f53897` |
| `049.X` | 11,910 | `f242aa620fbde243f9c5fb56c884655a` |
| `050.X` | 12,000 | `5ab081ed5d7e810a3177568fc80aab41` |
| `051.X` | 11,944 | `248c533b6ebf06b9664b00a9f1d44689` |
| `052.X` | 12,046 | `81492ec57b8f9d34e4ac608119536f51` |
| `053.X` | 12,164 | `bb18e405186c052faea606f272989ae6` |
| `054.X` | 12,041 | `09b0d8c60f42fba6afbf646a8f3ee25a` |
| `055.X` | 11,975 | `623eb77af995c9d36e01ef116ecab2b2` |
| `056.X` | 12,006 | `9ccf4789e933fd75fed8736b6ba0a2e7` |
| `057.X` | 12,000 | `f01d95c7fc8120ce152516b0faf46d59` |
| `058.X` | 11,936 | `76518982ccf614d8f80b270a0e450099` |
| `059.X` | 11,955 | `6f6a58b131d97c6200ed4b0cc0bcc756` |
| `060.X` | 12,074 | `62b710c1aff8820b6178e0c5f2d0aba1` |
| `061.X` | 12,075 | `9d4ee252c0ad9091df5b2f5ed86cd349` |
| `062.X` | 11,865 | `e94aaa5d2b41927102f0c2fe9489e6a5` |
| `128.X` | 11,875 | `5de7f688a416e2b4a4c834a6ab42ebe7` |
| `129.X` | 11,714 | `9edff55f68926433762734b67cfb9387` |
| `130.X` | 12,299 | `2fbaf3e76d35653daa82a8fbe60783f6` |
| `131.X` | 11,912 | `abf08c73047cf73b26d2dfb712380f52` |
| `132.X` | 12,105 | `1146c4181b351623b7c1328e9946ce2a` |
| `133.X` | 11,822 | `ee2ef950d1c63e62e9474b4fd4457b28` |
| `134.X` | 11,446 | `55059405f77a2d8dc86b9bf72e859bc7` |
| `135.X` | 11,499 | `a49392585dc966caa49269c2d776b1f0` |
| `138.X` | 11,462 | `ec0071679c477c8ea638490324eb8aae` |
| `139.X` | 11,470 | `8fca9ca62df8ee4eed268395bf29452e` |
| `140.X` | 11,435 | `5cd94e82eca7a327b80532578ee7e2b6` |
| `141.X` | 11,707 | `cbd182b0213501069cb2a761d07d19b9` |
| `142.X` | 11,478 | `21c6f8b279dac34c79e839cde28fa673` |
| `143.X` | 12,128 | `eb7178896cd98a1f4b4b8116cb596a70` |
| `200.X` | 12,182 | `13ff02cbbec83d7b6e3961248192a4a5` |
| `201.X` | 11,412 | `62957c240ffa5586da1c2b8a3d17bcec` |
| `202.X` | 12,552 | `b821905cc157814e6217e3ecb6c2e849` |
| `204.X` | 13,042 | `3e70d0e6e19028434cb34b3b126d3f4b` |
| `205.X` | 12,319 | `4a2b29e20bf1de2324dcefba6004294b` |
| `206.X` | 11,406 | `b99f183fefbef0152de4dc0d7a411608` |
| `207.X` | 11,827 | `0d4c20984c39241bcf20a9682a8958b0` |
| `208.X` | 11,391 | `162ec4b7e138ce6c479e45261712db12` |
| `209.X` | 11,601 | `803be0c44b7d3ba591ed84b91bb833de` |
| `210.X` | 11,391 | `fddf74c4c51700e95367c72607b8f502` |
| `211.X` | 12,068 | `d34563317b573fe1465dba8dbf112bb3` |
| `212.X` | 11,471 | `20ad150237c89691f8e874c7fb80c3d6` |
| `213.X` | 11,963 | `ae3828e5be44d84880ac8152489a5e19` |
| `214.X` | 12,684 | `0c154a13c32747a8e9905b7e375d5523` |
| `215.X` | 12,330 | `228573a926d0a985d97c365c14beebed` |
| `216.X` | 11,874 | `8528ee724747004e3191958d74794fb9` |
| `217.X` | 11,391 | `41bfcf26df4e13785c515ec5b861be06` |
| `218.X` | 11,461 | `feb987dd94447408e5ab286295613376` |
| `219.X` | 11,798 | `a2551a17dcab9b106982b21e10a67b3e` |
| `220.X` | 11,380 | `0a61da623dac63d14e72c4c67b2209be` |
| `221.X` | 12,474 | `4628fad31e578e3e764b30cc8e064856` |
| `222.X` | 12,585 | `92fa60e64bf2c55e71b3150139451e8a` |
| `223.X` | 12,326 | `be0cecadb6686a91756901fe11250151` |
| `224.X` | 12,405 | `40357df8a9ed367a7b08bfb264d30944` |
| `225.X` | 12,883 | `6ae6c5cee572517a747acd936666116a` |
| `226.X` | 12,081 | `be259118f6781d2701a84534acd3560b` |
| `227.X` | 12,565 | `440f85f20ad33f74bb83a276f4f460f4` |
| `228.X` | 12,303 | `484b6c92754b880e2d341749c4d15612` |
| `229.X` | 12,485 | `72eb4103cafd1fc34ffb50c5a1e06315` |
| `230.X` | 11,433 | `955f9ed2bbef7ec52632bd9232b67753` |
| `231.X` | 11,425 | `8138eb200bedb71138eb5680a2fdd47a` |
| `232.X` | 11,422 | `39a9acf2136b3ec88afcf073bc5ce408` |
| `233.X` | 11,698 | `a71a97016d804749d497df95ca225742` |
| `234.X` | 11,898 | `c68edc673c81b4429d6930346fc96f12` |
| `235.X` | 12,368 | `d6b040b67c7798da3ac0569bb5aedc35` |
| `236.X` | 12,208 | `f98526b7835ea5f4083dad70a47ad90a` |
| `237.X` | 12,192 | `48d86a5b74b7b31ba4f898dfd622a631` |
| `238.X` | 12,538 | `316e4c58b838bebf60be61a7b4e60ad0` |
| `239.X` | 12,088 | `640de584a24fe85eccd7c7f5275c9bab` |
| `240.X` | 12,254 | `61ab566d9b7a3c05a09c6879ee15981a` |
| `241.X` | 11,819 | `7ffc5180ee260ea220628a5679903162` |
| `242.X` | 11,973 | `cf59bcf1f609309ea9d06d04d12ba374` |
| `243.X` | 11,434 | `4a5a85bfefb2ad628e2641b01775861c` |
| `244.X` | 12,280 | `f0d66f73e21c66fa56defd7cd51ca721` |
| `254.X` | 11,701 | `8acc61e89ed9cdad6ac7879d9362edba` |
| `STARTUP.X` | 13,158 | `2f79f35e66da8f99bff777f6ba6aba77` |
| `TITLE.X` | 12,084 | `d25db1e6b7366551eb1da160b97f0b11` |

## `Original_Files\SY\` (57 files)

One file for each label bitmap in `Translation\SY` (`NAME.bmp` needs `SY\NAME.SY`). The four labels that are already in English on the disc (`CONTINUE.SY`, `COPY.SY`, `PUSH.SY`, `START.SY`) are not needed.

| File | Size (bytes) | MD5 |
|---|---:|---|
| `ADAN.SY` | 504 | `370f0bb1a0b6b534c3267ae3c20426e5` |
| `ARAN.SY` | 476 | `4fc1d3ef334464970b257c5e4af56673` |
| `BLADO.SY` | 478 | `9ffd6646b56fcf2d01ff6c927ea13c2a` |
| `BRAMUDO.SY` | 502 | `9c73c9818c1a1de2264e6704c64194ee` |
| `DEYE.SY` | 580 | `cd17dfe0be01d284755737904fcb8e06` |
| `DSCALE.SY` | 631 | `35ebdadf5b722761b5f3f7f927c6d9f4` |
| `DWATON.SY` | 716 | `4087300311e5ac409b379c52daee6747` |
| `EXIT.SY` | 255 | `78d3d1e86bac926def81511d88469d32` |
| `FLA.SY` | 358 | `fc5862414d1098dea787d6805ee407f3` |
| `GOBUDAN.SY` | 712 | `320731df0e921d541fcce68246e091ad` |
| `IE.SY` | 189 | `bcb6859687bef8b2fc070ea0fa21cae7` |
| `KAERAZU.SY` | 530 | `95792198c3787f054bbfd101cd44d098` |
| `KAIZOKU.SY` | 707 | `621c3cfb9889313216b0560333c89cc6` |
| `KEN.SY` | 302 | `5058f5b12e70bfb22037e63455bee705` |
| `KOKKYO.SY` | 529 | `e61363fae10cffd70231247a428a25e4` |
| `MINO.SY` | 607 | `8ec44a5dfda47edda47f9507084c982f` |
| `MOS.SY` | 275 | `fde1d279c669416eec4cb4e543c34b24` |
| `NOBISU.SY` | 443 | `77401cb8b83ada0ceb48166941dd3b4b` |
| `OASISU.SY` | 489 | `e23c3370fc6336b1894e5458c2bc0772` |
| `OUNOKARI.SY` | 600 | `eb786f197599d145804ccb4a48999734` |
| `RAIDEN.SY` | 500 | `0dd5e35fcbd48debd6801002ec88506f` |
| `ROID.SY` | 483 | `0ba40e2c91d945ccb62fe905e4152d31` |
| `RUNO.SY` | 305 | `690497a892c82448907095253b2304b2` |
| `SABAKU.SY` | 499 | `a205d7d00d77c0d25c5cb9f56d01ded1` |
| `SIYAI.SY` | 723 | `bd0c1bb70eac814e5d2edd717c5bd207` |
| `TABA.SY` | 438 | `d09900d786f4d1f412cbf0d240f36be9` |
| `TIZANMO.SY` | 642 | `829bde3f28b11c9f7c4a798c1e2b8dad` |
| `TIZANMU.SY` | 678 | `f61e6f5ff3f3023d9d4a634333299753` |
| `TURUGI.SY` | 291 | `1790b9df59600d8041037ad21df5322c` |
| `VALIS.SY` | 384 | `6f29daa59bf3166fe5157d7567243046` |
| `ZAX1.SY` | 379 | `5be4b1d11b38f354ed4571ddeb2a5bfb` |
| `ZAX10.SY` | 411 | `410510ed669e90cd404ba214a889c0a0` |
| `ZAX11.SY` | 383 | `d89c3a6b7aef34aad6af8827d675b6c9` |
| `ZAX12.SY` | 170 | `0ace24feecd1cc572a13aacf5a1ae939` |
| `ZAX13.SY` | 439 | `2a7d55d811e54fa797dd3988002d7d4c` |
| `ZAX14.SY` | 365 | `49957db8da644685561c27b0bb457a04` |
| `ZAX15.SY` | 296 | `1dd8bf371bdb119923a41d2fbe7a0d0a` |
| `ZAX16.SY` | 395 | `aff9082fc9191fca5464e9b6cfef80df` |
| `ZAX17.SY` | 421 | `1590aee2fd0e1d7c23bb9245e2362e68` |
| `ZAX18.SY` | 406 | `d9c2e26c8c15d15b2aea1808f2b37102` |
| `ZAX19.SY` | 506 | `fd3cd5db65c24604adf560b386a93305` |
| `ZAX2.SY` | 486 | `46969248df6ccf7786e3bc63c7b8a619` |
| `ZAX20.SY` | 424 | `61cd243ff0aa80d22d403585b23a4dd8` |
| `ZAX21.SY` | 392 | `fd68b61b92b465a597911b6175804687` |
| `ZAX22.SY` | 443 | `df4cb7ec8df5a52ea89d9e9abd1be2e7` |
| `ZAX23.SY` | 281 | `d4ab71672439787841d137d46d7d8076` |
| `ZAX24.SY` | 349 | `d76334f1a5107d5ca1bc71f9e58f60b3` |
| `ZAX25.SY` | 460 | `4fa1d23643514cc872136e3507f718a7` |
| `ZAX26.SY` | 169 | `be8f24c5f07ad5788f495d1dcf21baa9` |
| `ZAX3.SY` | 260 | `0fc6ed9b999c38a5da3451e208d6ef7f` |
| `ZAX4.SY` | 242 | `ceefa09a716b808bede78662190366f7` |
| `ZAX5.SY` | 422 | `af013fd0c5ed68e5a815c5a428b025f1` |
| `ZAX6.SY` | 263 | `60adeeed156246b7579a772b0bf50541` |
| `ZAX7.SY` | 195 | `8dd1b9c3cf27f98ffdd5daba81314a3d` |
| `ZAX8.SY` | 382 | `b5c4e72f344b6c629bc548d313ee42d2` |
| `ZAX9.SY` | 452 | `97b1d53dd6df65c7201e690556b13251` |
| `ZAXON.SY` | 494 | `66076490ca19c46437ffb2db337b06f8` |

## `Original_Files\AV\` (14 files, plus 2 optional)

One movie for each subtitle file in `Translation\AV_Subtitles` (`Vn.srt` needs `AV\Vn.AV`). `V13.AV` (only a scream) and `V17.AV` (no speech) have no subtitles; they are not needed and are not rebuilt. The `.AV` files are stored uncompressed on the disc.

| File | Size (bytes) | MD5 |
|---|---:|---|
| `V1.AV` | 4,280,320 | `c86c12a3e1a05710e02ef0a57ae098ce` |
| `V3.AV` | 4,483,072 | `6efa277e2bc30d39eb21d34dad5a65ab` |
| `V4.AV` | 12,435,456 | `004b291958b81616a8b7309afd05dee6` |
| `V5.AV` | 7,659,520 | `d3bd1aa106f60ca16ab6b1023275e419` |
| `V6.AV` | 9,867,264 | `e42211e667a5fc7ec1f6b0eb7ad26b6b` |
| `V7.AV` | 5,541,888 | `89f28217834dee6736eff779712177ef` |
| `V9.AV` | 5,271,552 | `04d78dd86dfafa516f58b332abae68c4` |
| `V10.AV` | 44,605,440 | `572072787263830ec06f7a384b8512a2` |
| `V11.AV` | 9,326,592 | `b6bd13c7c293801fbf47353d34610caa` |
| `V12.AV` | 6,262,784 | `c8faa7d440fd86d9bae7266891f12478` |
| `V13.AV` | 3,176,448 | `4ed29b2f9ea216f2605747976353b410` |
| `V14.AV` | 5,812,224 | `eaadae1f129f99de4013c3299db44964` |
| `V17.AV` | 4,595,712 | `df799afee96feaa859338bc41f6338e3` |
| `V18.AV` | 7,456,768 | `6ec6bac9e959af06fb67f18b27dbafaa` |
| `V19.AV` | 20,365,312 | `8a679dea51b8d60b4c839ff8fb1acb25` |
| `V20.AV` | 4,257,792 | `91e95965e0bddd38530aa6a723982189` |

