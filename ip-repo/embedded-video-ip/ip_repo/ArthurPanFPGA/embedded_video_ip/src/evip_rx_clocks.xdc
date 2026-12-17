set rx_gray [get_cells -hier -filter {NAME =~ *phy/gray_reg*}]
set rx_sync [get_cells -hier -filter {NAME =~ *phy/meta_reg*}]
set_max_delay -datapath_only 6 -from $rx_gray -to $rx_sync
set_bus_skew 5 -from $rx_gray -to $rx_sync
