# Services screenshots

What every Q, NS, MS and NOVA command looks like, recorded on a running network by [test/commands_test.sh](../test/commands_test.sh) and drawn by [web/scripts/shots.mjs](../web/scripts/shots.mjs). The nicks (Mei, Wei, Ling ...) and channels are samples; the replies are services' own. See the [command reference](../README.md#command-reference) for what each command does.

| Service | Screenshots |
| --- | --- |
| [NS, nickname services](#ns-nickname-services) | 23 |
| [Q, channel services](#q-channel-services) | 68 |
| [MS, memo services](#ms-memo-services) | 9 |
| [NOVA, channel registration](#nova-channel-registration) | 10 |

## NS, nickname services

**NS REGISTER free mail:** `/msg NS REGISTER mei@gmail.com`

![NS REGISTER free mail](screenshots/ns-register-free-mail.png)

**NS REGISTER:** `/msg NS REGISTER Mei@singnet.com.sg`

![NS REGISTER](screenshots/ns-register.png)

**NS AUTH wrong:** `/msg NS@services.galaxynet.cc AUTH Mei notmypassword`

![NS AUTH wrong](screenshots/ns-auth-wrong.png)

**NS AUTH:** `/msg NS@services.galaxynet.cc AUTH Mei 72FEESxA`

![NS AUTH](screenshots/ns-auth.png)

**NS WHOAMI:** `/msg NS WHOAMI`

![NS WHOAMI](screenshots/ns-whoami.png)

**NS INFO:** `/msg NS INFO Mei`

![NS INFO](screenshots/ns-info.png)

**NS PASS:** `/msg NS PASS 72FEESxA KopiPeng`

![NS PASS](screenshots/ns-pass.png)

**NS PASS wrong:** `/msg NS PASS wrongpass KopiPengx`

![NS PASS wrong](screenshots/ns-pass-wrong.png)

**NS PERM STATUS:** `/msg NS PERM STATUS`

![NS PERM STATUS](screenshots/ns-perm-status.png)

**NS PERM APPLY:** `/msg NS PERM APPLY I host the Friday quiz in #Singapore`

![NS PERM APPLY](screenshots/ns-perm-apply.png)

**NS PERM STATUS pending:** `/msg NS PERM STATUS`

![NS PERM STATUS pending](screenshots/ns-perm-status-pending.png)

**NS PERM CANCEL:** `/msg NS PERM CANCEL`

![NS PERM CANCEL](screenshots/ns-perm-cancel.png)

**NS PERM LIST:** `/msg NS PERM LIST`

![NS PERM LIST](screenshots/ns-perm-list.png)

**NS PERM APPROVE:** `/msg NS PERM APPROVE Mei Quiz host`

![NS PERM APPROVE](screenshots/ns-perm-approve.png)

**NS PERM REJECT:** `/msg NS PERM REJECT Ling Apply again once the Gazette is out`

![NS PERM REJECT](screenshots/ns-perm-reject.png)

**NS PERM ADD:** `/msg NS PERM ADD Wei Network bot owner`

![NS PERM ADD](screenshots/ns-perm-add.png)

**NS PERM DEL:** `/msg NS PERM DEL Wei No longer needed`

![NS PERM DEL](screenshots/ns-perm-del.png)

**NS PERM LIST user denied:** `/msg NS PERM LIST`

![NS PERM LIST user denied](screenshots/ns-perm-list-user-denied.png)

**NS PERM STATUS approved:** `/msg NS PERM STATUS`

![NS PERM STATUS approved](screenshots/ns-perm-status-approved.png)

**NS REMOVE:** `/msg NS REMOVE Farah NH3pLoWe`

![NS REMOVE](screenshots/ns-remove.png)

**NS2 WHOAMI:** `/msg NS2 WHOAMI`

![NS2 WHOAMI](screenshots/ns2-whoami.png)

**NS AUTH memo waiting:** `/msg NS@services.galaxynet.cc AUTH Ling 5ay0FeNa`

![NS AUTH memo waiting](screenshots/ns-auth-memo-waiting.png)

**NS UNREGISTER:** `/msg NS UNREGISTER`

![NS UNREGISTER](screenshots/ns-unregister.png)

## Q, channel services

**Q CHANINFO:** `/msg Q CHANINFO #Singapore`

![Q CHANINFO](screenshots/q-chaninfo.png)

**Q ACCESS:** `/msg Q ACCESS #Singapore`

![Q ACCESS](screenshots/q-access.png)

**Q ADD:** `/msg Q ADD #Singapore Wei 100`

![Q ADD](screenshots/q-add.png)

**Q ADD too high:** `/msg Q ADD #Singapore Ling 100`

![Q ADD too high](screenshots/q-add-too-high.png)

**Q LIST:** `/msg Q LIST #Singapore`

![Q LIST](screenshots/q-list.png)

**Q CHECK:** `/msg Q CHECK #Singapore Wei`

![Q CHECK](screenshots/q-check.png)

**Q GACCESS:** `/msg Q GACCESS`

![Q GACCESS](screenshots/q-gaccess.png)

**Q OPME:** `/msg Q OPME #Singapore`

![Q OPME](screenshots/q-opme.png)

**Q DEOPME:** `/msg Q DEOPME #Singapore`

![Q DEOPME](screenshots/q-deopme.png)

**Q OPME all:** `/msg Q OPME`

![Q OPME all](screenshots/q-opme-all.png)

**Q VOICEME:** `/msg Q VOICEME #Singapore`

![Q VOICEME](screenshots/q-voiceme.png)

**Q VOICE:** `/msg Q VOICE #Singapore Ling`

![Q VOICE](screenshots/q-voice.png)

**Q CHTOPIC:** `/msg Q CHTOPIC #Singapore Kopi, quiz nights and old friends`

![Q CHTOPIC](screenshots/q-chtopic.png)

**Q OP denied:** `/msg Q OP #Singapore Ling`

![Q OP denied](screenshots/q-op-denied.png)

**Q CHLV:** `/msg Q CHLV #Singapore Wei 200`

![Q CHLV](screenshots/q-chlv.png)

**Q OP:** `/msg Q OP #Singapore Ling`

![Q OP](screenshots/q-op.png)

**Q DEOP:** `/msg Q DEOP #Singapore Ling`

![Q DEOP](screenshots/q-deop.png)

**Q DEOP higher:** `/msg Q DEOP #Singapore Mei`

![Q DEOP higher](screenshots/q-deop-higher.png)

**Q BAN:** `/msg Q BAN #Singapore *!*@flood.example.com`

![Q BAN](screenshots/q-ban.png)

**Q BANS:** `/msg Q BANS #Singapore`

![Q BANS](screenshots/q-bans.png)

**Q UNBAN:** `/msg Q UNBAN #Singapore AdBot`

![Q UNBAN](screenshots/q-unban.png)

**Q KICK:** `/msg Q KICK #Singapore AdBot No adverts here`

![Q KICK](screenshots/q-kick.png)

**Q KICKBAN:** `/msg Q KICKBAN #Singapore AdBot Adverts again`

![Q KICKBAN](screenshots/q-kickban.png)

**Q PBAN denied:** `/msg Q PBAN #Singapore *!*@spam.example.com`

![Q PBAN denied](screenshots/q-pban-denied.png)

**Q PBAN:** `/msg Q PBAN #Singapore *!*@spam.example.com Advertising`

![Q PBAN](screenshots/q-pban.png)

**Q PBANS:** `/msg Q PBANS #Singapore`

![Q PBANS](screenshots/q-pbans.png)

**Q UNPBAN:** `/msg Q UNPBAN #Singapore *!*@spam.example.com`

![Q UNPBAN](screenshots/q-unpban.png)

**Q CLEARBANS:** `/msg Q CLEARBANS #Singapore`

![Q CLEARBANS](screenshots/q-clearbans.png)

**Q CLEARVOICE:** `/msg Q CLEARVOICE #Singapore`

![Q CLEARVOICE](screenshots/q-clearvoice.png)

**Q CLEAROPS:** `/msg Q CLEAROPS #Singapore`

![Q CLEAROPS](screenshots/q-clearops.png)

**Q CLEARMODES:** `/msg Q CLEARMODES #Singapore`

![Q CLEARMODES](screenshots/q-clearmodes.png)

**Q CLEAR:** `/msg Q CLEAR #Singapore`

![Q CLEAR](screenshots/q-clear.png)

**Q AOP denied:** `/msg Q AOP #Singapore Wei ON`

![Q AOP denied](screenshots/q-aop-denied.png)

**Q AOP:** `/msg Q AOP #Singapore Wei ON`

![Q AOP](screenshots/q-aop.png)

**Q AVOICE:** `/msg Q AVOICE #Singapore Ling ON`

![Q AVOICE](screenshots/q-avoice.png)

**Q DEOPNU:** `/msg Q DEOPNU #Singapore`

![Q DEOPNU](screenshots/q-deopnu.png)

**Q SET CHANINFO:** `/msg Q SET #Singapore CHANINFO Singapore chat, since 1996`

![Q SET CHANINFO](screenshots/q-set-chaninfo.png)

**Q SET STRICTTOPIC:** `/msg Q SET #Singapore STRICTTOPIC ON`

![Q SET STRICTTOPIC](screenshots/q-set-stricttopic.png)

**Q SET DEFTOPIC:** `/msg Q SET #Singapore DEFTOPIC Welcome to #Singapore`

![Q SET DEFTOPIC](screenshots/q-set-deftopic.png)

**Q SET DEFMODE:** `/msg Q SET #Singapore DEFMODE +ntk kopi`

![Q SET DEFMODE](screenshots/q-set-defmode.png)

**Q SET STRICTOPS:** `/msg Q SET #Singapore STRICTOPS ON`

![Q SET STRICTOPS](screenshots/q-set-strictops.png)

**Q SET NOOP:** `/msg Q SET #Singapore NOOP OFF`

![Q SET NOOP](screenshots/q-set-noop.png)

**Q KEY:** `/msg Q KEY #Singapore`

![Q KEY](screenshots/q-key.png)

**Q KEY denied:** `/msg Q KEY #Singapore`

![Q KEY denied](screenshots/q-key-denied.png)

**Q INVITE:** `/msg Q INVITE #Singapore`

![Q INVITE](screenshots/q-invite.png)

**Q STATUS:** `/msg Q STATUS #Singapore`

![Q STATUS](screenshots/q-status.png)

**Q CYCLE:** `/msg Q CYCLE #Singapore`

![Q CYCLE](screenshots/q-cycle.png)

**Q SET CHANNOTELVL:** `/msg Q SET #Singapore CHANNOTELVL 50`

![Q SET CHANNOTELVL](screenshots/q-set-channotelvl.png)

**Q CHANNOTELVL:** `/msg Q CHANNOTELVL #Singapore 100`

![Q CHANNOTELVL](screenshots/q-channotelvl.png)

**Q SET NOCHANNOTES:** `/msg Q SET #Singapore NOCHANNOTES OFF`

![Q SET NOCHANNOTES](screenshots/q-set-nochannotes.png)

**Q CHANSUP:** `/msg Q CHANSUP OFF`

![Q CHANSUP](screenshots/q-chansup.png)

**Q CHANSUP on:** `/msg Q CHANSUP ON`

![Q CHANSUP on](screenshots/q-chansup-on.png)

**Q REMOVE:** `/msg Q REMOVE #Singapore Ling`

![Q REMOVE](screenshots/q-remove.png)

**Q REMOVEME:** `/msg Q REMOVEME #Singapore`

![Q REMOVEME](screenshots/q-removeme.png)

**Q2 CHANINFO:** `/msg Q2 CHANINFO #Singapore`

![Q2 CHANINFO](screenshots/q2-chaninfo.png)

**Q2 ACCESS:** `/msg Q2 ACCESS #Singapore`

![Q2 ACCESS](screenshots/q2-access.png)

**Q TRANSFER too new:** `/msg Q TRANSFER #Singapore Wei`

![Q TRANSFER too new](screenshots/q-transfer-too-new.png)

**Q TRANSFER not owner:** `/msg Q TRANSFER #Singapore Wei`

![Q TRANSFER not owner](screenshots/q-transfer-not-owner.png)

**Q TRANSFER LIST:** `/msg Q TRANSFER LIST`

![Q TRANSFER LIST](screenshots/q-transfer-list.png)

**Q SPAM denied:** `/msg Q SPAM #Singapore WARN spam`

![Q SPAM denied](screenshots/q-spam-denied.png)

**Q SPAM WARN:** `/msg Q SPAM #Singapore WARN advertising in #Singapore`

![Q SPAM WARN](screenshots/q-spam-warn.png)

**Q SPAM NOOP:** `/msg Q SPAM #Singapore NOOP advertising again`

![Q SPAM NOOP](screenshots/q-spam-noop.png)

**Q SET NOOP locked:** `/msg Q SET #Singapore NOOP OFF`

![Q SET NOOP locked](screenshots/q-set-noop-locked.png)

**Q SPAM:** `/msg Q SPAM #Singapore`

![Q SPAM](screenshots/q-spam.png)

**Q SPAM LIST:** `/msg Q SPAM LIST`

![Q SPAM LIST](screenshots/q-spam-list.png)

**Q SPAM LIFT:** `/msg Q SPAM #Singapore LIFT cleaned up`

![Q SPAM LIFT](screenshots/q-spam-lift.png)

**Q FORGET denied:** `/msg Q FORGET #Singapore`

![Q FORGET denied](screenshots/q-forget-denied.png)

**Q FORGET:** `/msg Q FORGET #Singapore`

![Q FORGET](screenshots/q-forget.png)

## MS, memo services

**MS NOTE:** `/msg MS NOTE Ling Jom makan after the quiz?`

![MS NOTE](screenshots/ms-note.png)

**MS LIST:** `/msg MS LIST`

![MS LIST](screenshots/ms-list.png)

**MS READ:** `/msg MS READ 3`

![MS READ](screenshots/ms-read.png)

**MS ERASE:** `/msg MS ERASE 3`

![MS ERASE](screenshots/ms-erase.png)

**MS NOTE channel:** `/msg MS NOTE #Singapore Quiz moves to 9pm this Friday`

![MS NOTE channel](screenshots/ms-note-channel.png)

**MS EMAIL:** `/msg MS EMAIL Mei@starhub.net.sg`

![MS EMAIL](screenshots/ms-email.png)

**MS SET EMAILFWD:** `/msg MS SET EMAILFWD ON`

![MS SET EMAILFWD](screenshots/ms-set-emailfwd.png)

**MS SET SHOWEMAIL:** `/msg MS SET SHOWEMAIL ON`

![MS SET SHOWEMAIL](screenshots/ms-set-showemail.png)

**MS SET SHOWEMAIL off:** `/msg MS SET SHOWEMAIL OFF`

![MS SET SHOWEMAIL off](screenshots/ms-set-showemail-off.png)

## NOVA, channel registration

**NOVA REGISTER too few:** `/msg NOVA REGISTER #Singapore Ahmad Bee`

![NOVA REGISTER too few](screenshots/nova-register-too-few.png)

**NOVA REGISTER:** `/msg NOVA REGISTER #Singapore Ahmad Bee Chong Devi Eng Farah`

![NOVA REGISTER](screenshots/nova-register.png)

**NOVA STATUS:** `/msg NOVA STATUS`

![NOVA STATUS](screenshots/nova-status.png)

**NOVA LIST:** `/msg NOVA LIST`

![NOVA LIST](screenshots/nova-list.png)

**NOVA APPROVE:** `/msg NOVA APPROVE #Singapore`

![NOVA APPROVE](screenshots/nova-approve.png)

**NOVA CANCEL:** `/msg NOVA CANCEL`

![NOVA CANCEL](screenshots/nova-cancel.png)

**NOVA REJECT:** `/msg NOVA REJECT #Kopi Supporters must use the channel`

![NOVA REJECT](screenshots/nova-reject.png)

**NOVA STATUS rejected:** `/msg NOVA STATUS`

![NOVA STATUS rejected](screenshots/nova-status-rejected.png)

**NOVA LIST user denied:** `/msg NOVA LIST`

![NOVA LIST user denied](screenshots/nova-list-user-denied.png)

**NOVA2 STATUS:** `/msg NOVA2 STATUS`

![NOVA2 STATUS](screenshots/nova2-status.png)
