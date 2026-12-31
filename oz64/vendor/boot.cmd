setenv loadaddr 0x84000000
if test -z "${efi}"; then setenv efi row-boot-oz64/helloworld.efi; fi
dhcp
tftpboot ${loadaddr} ${efi}
bootefi ${loadaddr}
