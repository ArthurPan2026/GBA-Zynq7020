# Definitional proc to organize widgets for parameters.
proc init_gui { IPINST } {
  ipgui::add_param $IPINST -name "Component_Name"
  #Adding Page
  set Page_0 [ipgui::add_page $IPINST -name "Page 0"]
  ipgui::add_param $IPINST -name "BITS" -parent ${Page_0}
  ipgui::add_param $IPINST -name "CLOCK_SOURCE" -parent ${Page_0}
  ipgui::add_param $IPINST -name "DEPTH" -parent ${Page_0}
  ipgui::add_param $IPINST -name "ENABLE_MONITOR" -parent ${Page_0}
  ipgui::add_param $IPINST -name "ENABLE_RX" -parent ${Page_0}
  ipgui::add_param $IPINST -name "ENABLE_TX" -parent ${Page_0}
  ipgui::add_param $IPINST -name "MON_DEPTH" -parent ${Page_0}
  ipgui::add_param $IPINST -name "RATE" -parent ${Page_0}
  ipgui::add_param $IPINST -name "RX_DEPTH" -parent ${Page_0}
  ipgui::add_param $IPINST -name "SLOT" -parent ${Page_0}


}

proc update_PARAM_VALUE.BITS { PARAM_VALUE.BITS } {
	# Procedure called to update BITS when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.BITS { PARAM_VALUE.BITS } {
	# Procedure called to validate BITS
	return true
}

proc update_PARAM_VALUE.CLOCK_SOURCE { PARAM_VALUE.CLOCK_SOURCE } {
	# Procedure called to update CLOCK_SOURCE when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.CLOCK_SOURCE { PARAM_VALUE.CLOCK_SOURCE } {
	# Procedure called to validate CLOCK_SOURCE
	return true
}

proc update_PARAM_VALUE.DEPTH { PARAM_VALUE.DEPTH } {
	# Procedure called to update DEPTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.DEPTH { PARAM_VALUE.DEPTH } {
	# Procedure called to validate DEPTH
	return true
}

proc update_PARAM_VALUE.ENABLE_MONITOR { PARAM_VALUE.ENABLE_MONITOR } {
	# Procedure called to update ENABLE_MONITOR when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.ENABLE_MONITOR { PARAM_VALUE.ENABLE_MONITOR } {
	# Procedure called to validate ENABLE_MONITOR
	return true
}

proc update_PARAM_VALUE.ENABLE_RX { PARAM_VALUE.ENABLE_RX } {
	# Procedure called to update ENABLE_RX when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.ENABLE_RX { PARAM_VALUE.ENABLE_RX } {
	# Procedure called to validate ENABLE_RX
	return true
}

proc update_PARAM_VALUE.ENABLE_TX { PARAM_VALUE.ENABLE_TX } {
	# Procedure called to update ENABLE_TX when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.ENABLE_TX { PARAM_VALUE.ENABLE_TX } {
	# Procedure called to validate ENABLE_TX
	return true
}

proc update_PARAM_VALUE.MON_DEPTH { PARAM_VALUE.MON_DEPTH } {
	# Procedure called to update MON_DEPTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.MON_DEPTH { PARAM_VALUE.MON_DEPTH } {
	# Procedure called to validate MON_DEPTH
	return true
}

proc update_PARAM_VALUE.RATE { PARAM_VALUE.RATE } {
	# Procedure called to update RATE when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.RATE { PARAM_VALUE.RATE } {
	# Procedure called to validate RATE
	return true
}

proc update_PARAM_VALUE.RX_DEPTH { PARAM_VALUE.RX_DEPTH } {
	# Procedure called to update RX_DEPTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.RX_DEPTH { PARAM_VALUE.RX_DEPTH } {
	# Procedure called to validate RX_DEPTH
	return true
}

proc update_PARAM_VALUE.SLOT { PARAM_VALUE.SLOT } {
	# Procedure called to update SLOT when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.SLOT { PARAM_VALUE.SLOT } {
	# Procedure called to validate SLOT
	return true
}


proc update_MODELPARAM_VALUE.CLOCK_SOURCE { MODELPARAM_VALUE.CLOCK_SOURCE PARAM_VALUE.CLOCK_SOURCE } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.CLOCK_SOURCE}] ${MODELPARAM_VALUE.CLOCK_SOURCE}
}

proc update_MODELPARAM_VALUE.RATE { MODELPARAM_VALUE.RATE PARAM_VALUE.RATE } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.RATE}] ${MODELPARAM_VALUE.RATE}
}

proc update_MODELPARAM_VALUE.BITS { MODELPARAM_VALUE.BITS PARAM_VALUE.BITS } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.BITS}] ${MODELPARAM_VALUE.BITS}
}

proc update_MODELPARAM_VALUE.SLOT { MODELPARAM_VALUE.SLOT PARAM_VALUE.SLOT } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.SLOT}] ${MODELPARAM_VALUE.SLOT}
}

proc update_MODELPARAM_VALUE.DEPTH { MODELPARAM_VALUE.DEPTH PARAM_VALUE.DEPTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.DEPTH}] ${MODELPARAM_VALUE.DEPTH}
}

proc update_MODELPARAM_VALUE.ENABLE_TX { MODELPARAM_VALUE.ENABLE_TX PARAM_VALUE.ENABLE_TX } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.ENABLE_TX}] ${MODELPARAM_VALUE.ENABLE_TX}
}

proc update_MODELPARAM_VALUE.ENABLE_RX { MODELPARAM_VALUE.ENABLE_RX PARAM_VALUE.ENABLE_RX } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.ENABLE_RX}] ${MODELPARAM_VALUE.ENABLE_RX}
}

proc update_MODELPARAM_VALUE.ENABLE_MONITOR { MODELPARAM_VALUE.ENABLE_MONITOR PARAM_VALUE.ENABLE_MONITOR } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.ENABLE_MONITOR}] ${MODELPARAM_VALUE.ENABLE_MONITOR}
}

proc update_MODELPARAM_VALUE.RX_DEPTH { MODELPARAM_VALUE.RX_DEPTH PARAM_VALUE.RX_DEPTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.RX_DEPTH}] ${MODELPARAM_VALUE.RX_DEPTH}
}

proc update_MODELPARAM_VALUE.MON_DEPTH { MODELPARAM_VALUE.MON_DEPTH PARAM_VALUE.MON_DEPTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.MON_DEPTH}] ${MODELPARAM_VALUE.MON_DEPTH}
}

