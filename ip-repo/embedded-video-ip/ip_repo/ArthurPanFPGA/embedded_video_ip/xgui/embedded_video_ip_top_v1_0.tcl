# Definitional proc to organize widgets for parameters.
proc init_gui { IPINST } {
  ipgui::add_param $IPINST -name "Component_Name"
  #Adding Page
  set Page_0 [ipgui::add_page $IPINST -name "Page 0"]
  ipgui::add_param $IPINST -name "AUDIO_REALTIME" -parent ${Page_0}
  ipgui::add_param $IPINST -name "AUDIO_SAMPLE_RATE_HZ" -parent ${Page_0}
  ipgui::add_param $IPINST -name "AUDIO_STOP_ON_LOSS" -parent ${Page_0}
  ipgui::add_param $IPINST -name "AUDIO_TAGGED" -parent ${Page_0}
  ipgui::add_param $IPINST -name "AXI_ADDR_WIDTH" -parent ${Page_0}
  ipgui::add_param $IPINST -name "COLORIMETRY" -parent ${Page_0}
  ipgui::add_param $IPINST -name "DIRECTION" -parent ${Page_0}
  ipgui::add_param $IPINST -name "DVI_ONLY" -parent ${Page_0}
  ipgui::add_param $IPINST -name "ENABLE_HDMI_AUDIO" -parent ${Page_0}
  ipgui::add_param $IPINST -name "EXTERNAL_AUDIO_REF" -parent ${Page_0}
  ipgui::add_param $IPINST -name "MANAGED_AUDIO" -parent ${Page_0}
  ipgui::add_param $IPINST -name "MAX_INPUT_HEIGHT" -parent ${Page_0}
  ipgui::add_param $IPINST -name "MAX_INPUT_WIDTH" -parent ${Page_0}
  ipgui::add_param $IPINST -name "RX_ENABLE_YCC" -parent ${Page_0}
  ipgui::add_param $IPINST -name "SUPPORTED_VICS" -parent ${Page_0}
  ipgui::add_param $IPINST -name "YCC_RANGE" -parent ${Page_0}


}

proc update_PARAM_VALUE.AUDIO_REALTIME { PARAM_VALUE.AUDIO_REALTIME } {
	# Procedure called to update AUDIO_REALTIME when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.AUDIO_REALTIME { PARAM_VALUE.AUDIO_REALTIME } {
	# Procedure called to validate AUDIO_REALTIME
	return true
}

proc update_PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ { PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ } {
	# Procedure called to update AUDIO_SAMPLE_RATE_HZ when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ { PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ } {
	# Procedure called to validate AUDIO_SAMPLE_RATE_HZ
	return true
}

proc update_PARAM_VALUE.AUDIO_STOP_ON_LOSS { PARAM_VALUE.AUDIO_STOP_ON_LOSS } {
	# Procedure called to update AUDIO_STOP_ON_LOSS when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.AUDIO_STOP_ON_LOSS { PARAM_VALUE.AUDIO_STOP_ON_LOSS } {
	# Procedure called to validate AUDIO_STOP_ON_LOSS
	return true
}

proc update_PARAM_VALUE.AUDIO_TAGGED { PARAM_VALUE.AUDIO_TAGGED } {
	# Procedure called to update AUDIO_TAGGED when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.AUDIO_TAGGED { PARAM_VALUE.AUDIO_TAGGED } {
	# Procedure called to validate AUDIO_TAGGED
	return true
}

proc update_PARAM_VALUE.AXI_ADDR_WIDTH { PARAM_VALUE.AXI_ADDR_WIDTH } {
	# Procedure called to update AXI_ADDR_WIDTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.AXI_ADDR_WIDTH { PARAM_VALUE.AXI_ADDR_WIDTH } {
	# Procedure called to validate AXI_ADDR_WIDTH
	return true
}

proc update_PARAM_VALUE.COLORIMETRY { PARAM_VALUE.COLORIMETRY } {
	# Procedure called to update COLORIMETRY when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.COLORIMETRY { PARAM_VALUE.COLORIMETRY } {
	# Procedure called to validate COLORIMETRY
	return true
}

proc update_PARAM_VALUE.DIRECTION { PARAM_VALUE.DIRECTION } {
	# Procedure called to update DIRECTION when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.DIRECTION { PARAM_VALUE.DIRECTION } {
	# Procedure called to validate DIRECTION
	return true
}

proc update_PARAM_VALUE.DVI_ONLY { PARAM_VALUE.DVI_ONLY } {
	# Procedure called to update DVI_ONLY when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.DVI_ONLY { PARAM_VALUE.DVI_ONLY } {
	# Procedure called to validate DVI_ONLY
	return true
}

proc update_PARAM_VALUE.ENABLE_HDMI_AUDIO { PARAM_VALUE.ENABLE_HDMI_AUDIO } {
	# Procedure called to update ENABLE_HDMI_AUDIO when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.ENABLE_HDMI_AUDIO { PARAM_VALUE.ENABLE_HDMI_AUDIO } {
	# Procedure called to validate ENABLE_HDMI_AUDIO
	return true
}

proc update_PARAM_VALUE.EXTERNAL_AUDIO_REF { PARAM_VALUE.EXTERNAL_AUDIO_REF } {
	# Procedure called to update EXTERNAL_AUDIO_REF when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.EXTERNAL_AUDIO_REF { PARAM_VALUE.EXTERNAL_AUDIO_REF } {
	# Procedure called to validate EXTERNAL_AUDIO_REF
	return true
}

proc update_PARAM_VALUE.MANAGED_AUDIO { PARAM_VALUE.MANAGED_AUDIO } {
	# Procedure called to update MANAGED_AUDIO when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.MANAGED_AUDIO { PARAM_VALUE.MANAGED_AUDIO } {
	# Procedure called to validate MANAGED_AUDIO
	return true
}

proc update_PARAM_VALUE.MAX_INPUT_HEIGHT { PARAM_VALUE.MAX_INPUT_HEIGHT } {
	# Procedure called to update MAX_INPUT_HEIGHT when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.MAX_INPUT_HEIGHT { PARAM_VALUE.MAX_INPUT_HEIGHT } {
	# Procedure called to validate MAX_INPUT_HEIGHT
	return true
}

proc update_PARAM_VALUE.MAX_INPUT_WIDTH { PARAM_VALUE.MAX_INPUT_WIDTH } {
	# Procedure called to update MAX_INPUT_WIDTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.MAX_INPUT_WIDTH { PARAM_VALUE.MAX_INPUT_WIDTH } {
	# Procedure called to validate MAX_INPUT_WIDTH
	return true
}

proc update_PARAM_VALUE.RX_ENABLE_YCC { PARAM_VALUE.RX_ENABLE_YCC } {
	# Procedure called to update RX_ENABLE_YCC when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.RX_ENABLE_YCC { PARAM_VALUE.RX_ENABLE_YCC } {
	# Procedure called to validate RX_ENABLE_YCC
	return true
}

proc update_PARAM_VALUE.SUPPORTED_VICS { PARAM_VALUE.SUPPORTED_VICS } {
	# Procedure called to update SUPPORTED_VICS when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.SUPPORTED_VICS { PARAM_VALUE.SUPPORTED_VICS } {
	# Procedure called to validate SUPPORTED_VICS
	return true
}

proc update_PARAM_VALUE.YCC_RANGE { PARAM_VALUE.YCC_RANGE } {
	# Procedure called to update YCC_RANGE when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.YCC_RANGE { PARAM_VALUE.YCC_RANGE } {
	# Procedure called to validate YCC_RANGE
	return true
}


proc update_MODELPARAM_VALUE.DIRECTION { MODELPARAM_VALUE.DIRECTION PARAM_VALUE.DIRECTION } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.DIRECTION}] ${MODELPARAM_VALUE.DIRECTION}
}

proc update_MODELPARAM_VALUE.RX_ENABLE_YCC { MODELPARAM_VALUE.RX_ENABLE_YCC PARAM_VALUE.RX_ENABLE_YCC } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.RX_ENABLE_YCC}] ${MODELPARAM_VALUE.RX_ENABLE_YCC}
}

proc update_MODELPARAM_VALUE.MAX_INPUT_WIDTH { MODELPARAM_VALUE.MAX_INPUT_WIDTH PARAM_VALUE.MAX_INPUT_WIDTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.MAX_INPUT_WIDTH}] ${MODELPARAM_VALUE.MAX_INPUT_WIDTH}
}

proc update_MODELPARAM_VALUE.MAX_INPUT_HEIGHT { MODELPARAM_VALUE.MAX_INPUT_HEIGHT PARAM_VALUE.MAX_INPUT_HEIGHT } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.MAX_INPUT_HEIGHT}] ${MODELPARAM_VALUE.MAX_INPUT_HEIGHT}
}

proc update_MODELPARAM_VALUE.AXI_ADDR_WIDTH { MODELPARAM_VALUE.AXI_ADDR_WIDTH PARAM_VALUE.AXI_ADDR_WIDTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.AXI_ADDR_WIDTH}] ${MODELPARAM_VALUE.AXI_ADDR_WIDTH}
}

proc update_MODELPARAM_VALUE.SUPPORTED_VICS { MODELPARAM_VALUE.SUPPORTED_VICS PARAM_VALUE.SUPPORTED_VICS } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.SUPPORTED_VICS}] ${MODELPARAM_VALUE.SUPPORTED_VICS}
}

proc update_MODELPARAM_VALUE.DVI_ONLY { MODELPARAM_VALUE.DVI_ONLY PARAM_VALUE.DVI_ONLY } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.DVI_ONLY}] ${MODELPARAM_VALUE.DVI_ONLY}
}

proc update_MODELPARAM_VALUE.ENABLE_HDMI_AUDIO { MODELPARAM_VALUE.ENABLE_HDMI_AUDIO PARAM_VALUE.ENABLE_HDMI_AUDIO } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.ENABLE_HDMI_AUDIO}] ${MODELPARAM_VALUE.ENABLE_HDMI_AUDIO}
}

proc update_MODELPARAM_VALUE.AUDIO_SAMPLE_RATE_HZ { MODELPARAM_VALUE.AUDIO_SAMPLE_RATE_HZ PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ}] ${MODELPARAM_VALUE.AUDIO_SAMPLE_RATE_HZ}
}

proc update_MODELPARAM_VALUE.EXTERNAL_AUDIO_REF { MODELPARAM_VALUE.EXTERNAL_AUDIO_REF PARAM_VALUE.EXTERNAL_AUDIO_REF } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.EXTERNAL_AUDIO_REF}] ${MODELPARAM_VALUE.EXTERNAL_AUDIO_REF}
}

proc update_MODELPARAM_VALUE.MANAGED_AUDIO { MODELPARAM_VALUE.MANAGED_AUDIO PARAM_VALUE.MANAGED_AUDIO } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.MANAGED_AUDIO}] ${MODELPARAM_VALUE.MANAGED_AUDIO}
}

proc update_MODELPARAM_VALUE.AUDIO_REALTIME { MODELPARAM_VALUE.AUDIO_REALTIME PARAM_VALUE.AUDIO_REALTIME } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.AUDIO_REALTIME}] ${MODELPARAM_VALUE.AUDIO_REALTIME}
}

proc update_MODELPARAM_VALUE.AUDIO_STOP_ON_LOSS { MODELPARAM_VALUE.AUDIO_STOP_ON_LOSS PARAM_VALUE.AUDIO_STOP_ON_LOSS } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.AUDIO_STOP_ON_LOSS}] ${MODELPARAM_VALUE.AUDIO_STOP_ON_LOSS}
}

proc update_MODELPARAM_VALUE.AUDIO_TAGGED { MODELPARAM_VALUE.AUDIO_TAGGED PARAM_VALUE.AUDIO_TAGGED } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.AUDIO_TAGGED}] ${MODELPARAM_VALUE.AUDIO_TAGGED}
}

proc update_MODELPARAM_VALUE.COLORIMETRY { MODELPARAM_VALUE.COLORIMETRY PARAM_VALUE.COLORIMETRY } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.COLORIMETRY}] ${MODELPARAM_VALUE.COLORIMETRY}
}

proc update_MODELPARAM_VALUE.YCC_RANGE { MODELPARAM_VALUE.YCC_RANGE PARAM_VALUE.YCC_RANGE } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.YCC_RANGE}] ${MODELPARAM_VALUE.YCC_RANGE}
}


proc _evip_is_on {parameter} {
  set value [string trim [get_property value $parameter]]
  return [expr {[string equal -nocase $value "1"] ||
                [string equal -nocase $value "true"] ||
                [string equal -nocase $value "on"] ||
                [string equal -nocase $value "enabled"]}]
}

proc _evip_set_enabled {parameter enabled} {
  if {$enabled} {
    set_property enabled true $parameter
  } else {
    set_property enabled false $parameter
  }
}

proc _evip_add_group {IPINST name page title tooltip} {
  set group [ipgui::add_group $IPINST -name $name -parent $page]
  set_property display_name $title $group
  set_property tooltip $tooltip $group
  return $group
}

proc _evip_add_param {IPINST param parent label tooltip widget} {
  set gui_param [ipgui::add_param $IPINST -name $param -parent $parent -widget $widget]
  set_property display_name $label $gui_param
  set_property tooltip $tooltip $gui_param
  return $gui_param
}

proc _evip_derived_width {param} {
  set m [get_property value $param]
  return [expr {$m & 12 ? 1920 : $m & 258 ? 1280 : $m & 240 ? 720 : 640}]
}
proc _evip_derived_height {param} {
  set m [get_property value $param]
  return [expr {$m & 12 ? 1080 : $m & 258 ? 720 : $m & 192 ? 576 : 480}]
}
proc validate_PARAM_VALUE.SUPPORTED_VICS {PARAM_VALUE.SUPPORTED_VICS} {
  set m [get_property value [set PARAM_VALUE.SUPPORTED_VICS]]
  if {[string is integer -strict $m] && $m >= 1 && $m <= 511 && ($m & 1)} {
    return true
  }
  set_property errmsg "Select a mask from 1 to 511 with bit 0 set (VIC 1)." [set PARAM_VALUE.SUPPORTED_VICS]
  return false
}
proc update_MODELPARAM_VALUE.SUPPORTED_VICS {MODELPARAM_VALUE.SUPPORTED_VICS PARAM_VALUE.SUPPORTED_VICS} {
  set_property value [get_property value [set PARAM_VALUE.SUPPORTED_VICS]] [set MODELPARAM_VALUE.SUPPORTED_VICS]
}

proc init_gui {IPINST} {
  set Page_Video [ipgui::add_page $IPINST -name "Video"]
  _evip_add_param $IPINST DIRECTION $Page_Video "Direction" "Build either a transmitter or a receiver." comboBox
  _evip_add_param $IPINST RX_ENABLE_YCC $Page_Video "RX YCbCr 4:4:4 and 4:2:2" "Convert YCbCr to full-range RGB." checkBox
  set Input_Group [_evip_add_group $IPINST "input_contract" $Page_Video \
    "视频输入 / Video Input" \
    "One AMD AXI4-Stream Video input. TUSER\[0\]=Start of Frame, TLAST=End of Line, one 24-bit pixel per accepted beat."]
  _evip_add_param $IPINST MAX_INPUT_WIDTH $Input_Group \
    "Derived Maximum Input Width" \
    "Automatically derived from the largest enabled output mode. Input width must equal the selected output mode." textEdit
  _evip_add_param $IPINST MAX_INPUT_HEIGHT $Input_Group \
    "Derived Maximum Input Height" \
    "Automatically derived from the largest enabled output mode. Input height must equal the selected output mode." textEdit
  set Static_Input [ipgui::add_static_text $IPINST -name "axis_video_contract" -parent $Input_Group \
    -text "Pixel packing: TDATA\[23:16\]=R, \[15:8\]=B, \[7:0\]=G (AMD UG934 RBG)."]

  set Page_Modes [ipgui::add_page $IPINST -name "TX Modes"]
  set Modes_Group [_evip_add_group $IPINST "output_mode_capabilities" $Page_Modes \
    "输出模式 / Output Modes" \
    "640x480p60/VIC 1 is always compiled. Enable only the additional modes required by the project."]
  set Static_Base_Mode [ipgui::add_static_text $IPINST -name "required_mode" -parent $Modes_Group \
    -text "Required: 640x480p60 (VIC 1)"]
  _evip_add_param $IPINST SUPPORTED_VICS $Modes_Group "TX format mask" "Bits 0 to 8 select VIC 1, 4, 34, 16, 2, 3, 17, 18, 19. Bit 0 is mandatory." textEdit
  set Static_Input_Rule [ipgui::add_static_text $IPINST -name "same_size_rule" -parent $Modes_Group \
    -text "The AXI Video input size must match the selected output mode. Scaling is external."]

  set Link_Group [_evip_add_group $IPINST "link_capabilities" $Page_Modes \
    "链路能力 / Link Capabilities" \
    "DVI-only fixes RGB and removes HDMI audio and packet capability from the synthesized design."]
  _evip_add_param $IPINST DVI_ONLY $Link_Group \
    "DVI-only build" \
    "When enabled, the build is RGB/DVI-only. The HDMI-audio selection is cleared and disabled. Otherwise PS selects DVI or HDMI at runtime; DVI-safe startup and fallback use RGB." checkBox

  set Page_HDMI [ipgui::add_page $IPINST -name "HDMI"]
  set Audio_Group [_evip_add_group $IPINST "hdmi_audio" $Page_HDMI \
    "音频 / Audio" "HDMI PCM audio is optional. DVI-only builds do not include HDMI audio."]
  _evip_add_param $IPINST ENABLE_HDMI_AUDIO $Audio_Group \
    "Include HDMI Audio" \
    "Compile the HDMI PCM packet path. DVI-only forces audio off and disables this control; the stored selection is restored when DVI-only is cleared." checkBox
  _evip_add_param $IPINST AUDIO_SAMPLE_RATE_HZ $Audio_Group \
    "Audio Sample Rate" "Supported rates: 32, 44.1, 48, 88.2, 96, 176.4 and 192 kHz." comboBox
  _evip_add_param $IPINST EXTERNAL_AUDIO_REF $Audio_Group \
    "External sample reference" "One audio_ref_ce pulse per stereo sample in audio_pcm_clk." checkBox

  _evip_add_param $IPINST MANAGED_AUDIO $Audio_Group "Runtime audio engine (100 MHz audio_pcm_clk)" "Runtime audio engine (100 MHz audio_pcm_clk)" checkBox
  _evip_add_param $IPINST AUDIO_REALTIME $Audio_Group "Real time instead of content preservation" "Real time instead of content preservation" checkBox
  _evip_add_param $IPINST AUDIO_TAGGED $Audio_Group "32 bit sample sequence in TUSER" "32 bit sample sequence in TUSER" checkBox
  _evip_add_param $IPINST AUDIO_STOP_ON_LOSS $Audio_Group "Stop after holdover expires" "Stop after holdover expires" checkBox
  set Color_Group [_evip_add_group $IPINST "ycbcr_profile" $Page_HDMI \
    "色彩参数 / YCbCr Parameters" \
    "PS selects RGB or YCbCr at runtime. These settings apply only when YCbCr is selected."]
  _evip_add_param $IPINST COLORIMETRY $Color_Group \
    "Colorimetry" "YCbCr colorimetry: BT.601 or BT.709." comboBox
  _evip_add_param $IPINST YCC_RANGE $Color_Group \
    "YCbCr Range" "YCbCr quantization range: Limited or Full." comboBox

  set Advanced_Group [_evip_add_group $IPINST "advanced" $Page_HDMI \
    "高级 / Advanced" "AXI-Lite control register address width."]
  _evip_add_param $IPINST AXI_ADDR_WIDTH $Advanced_Group \
    "AXI Address Width" "Minimum width is 12 bits for the register map." textEdit

}

proc update_PARAM_VALUE.MAX_INPUT_WIDTH {PARAM_VALUE.MAX_INPUT_WIDTH PARAM_VALUE.SUPPORTED_VICS} {
  set value_param [set PARAM_VALUE.MAX_INPUT_WIDTH]
  set_property value [_evip_derived_width [set PARAM_VALUE.SUPPORTED_VICS]] $value_param
  set_property enabled false $value_param
}

proc update_PARAM_VALUE.MAX_INPUT_HEIGHT {PARAM_VALUE.MAX_INPUT_HEIGHT PARAM_VALUE.SUPPORTED_VICS} {
  set value_param [set PARAM_VALUE.MAX_INPUT_HEIGHT]
  set_property value [_evip_derived_height [set PARAM_VALUE.SUPPORTED_VICS]] $value_param
  set_property enabled false $value_param
}

proc update_PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ {PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ PARAM_VALUE.ENABLE_HDMI_AUDIO PARAM_VALUE.DVI_ONLY} {
  set audio_param [set PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ]
  set enabled [expr {[_evip_is_on [set PARAM_VALUE.ENABLE_HDMI_AUDIO]] && ![_evip_is_on [set PARAM_VALUE.DVI_ONLY]]}]
  _evip_set_enabled $audio_param $enabled
}

proc update_PARAM_VALUE.ENABLE_HDMI_AUDIO {PARAM_VALUE.ENABLE_HDMI_AUDIO PARAM_VALUE.DVI_ONLY} {
  set audio_param [set PARAM_VALUE.ENABLE_HDMI_AUDIO]
  set dvi_only [_evip_is_on [set PARAM_VALUE.DVI_ONLY]]
  _evip_set_enabled $audio_param [expr {!$dvi_only}]
}

proc update_PARAM_VALUE.COLORIMETRY {PARAM_VALUE.COLORIMETRY PARAM_VALUE.DVI_ONLY} {
  set color_param [set PARAM_VALUE.COLORIMETRY]
  _evip_set_enabled $color_param [expr {![_evip_is_on [set PARAM_VALUE.DVI_ONLY]]}]
}

proc update_PARAM_VALUE.YCC_RANGE {PARAM_VALUE.YCC_RANGE PARAM_VALUE.DVI_ONLY} {
  set range_param [set PARAM_VALUE.YCC_RANGE]
  _evip_set_enabled $range_param [expr {![_evip_is_on [set PARAM_VALUE.DVI_ONLY]]}]
}

proc update_MODELPARAM_VALUE.MAX_INPUT_WIDTH {MODELPARAM_VALUE.MAX_INPUT_WIDTH PARAM_VALUE.MAX_INPUT_WIDTH} {
  set model_param [set MODELPARAM_VALUE.MAX_INPUT_WIDTH]
  set gui_param [set PARAM_VALUE.MAX_INPUT_WIDTH]
  set_property value [get_property value $gui_param] $model_param
}

proc update_MODELPARAM_VALUE.MAX_INPUT_HEIGHT {MODELPARAM_VALUE.MAX_INPUT_HEIGHT PARAM_VALUE.MAX_INPUT_HEIGHT} {
  set model_param [set MODELPARAM_VALUE.MAX_INPUT_HEIGHT]
  set gui_param [set PARAM_VALUE.MAX_INPUT_HEIGHT]
  set_property value [get_property value $gui_param] $model_param
}

proc update_MODELPARAM_VALUE.DVI_ONLY {MODELPARAM_VALUE.DVI_ONLY PARAM_VALUE.DVI_ONLY} {
  set model_param [set MODELPARAM_VALUE.DVI_ONLY]
  set gui_param [set PARAM_VALUE.DVI_ONLY]
  set_property value [get_property value $gui_param] $model_param
}

proc init_params {IPINST PARAM_VALUE.MAX_INPUT_WIDTH PARAM_VALUE.MAX_INPUT_HEIGHT PARAM_VALUE.SUPPORTED_VICS PARAM_VALUE.ENABLE_HDMI_AUDIO PARAM_VALUE.DVI_ONLY PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ PARAM_VALUE.COLORIMETRY PARAM_VALUE.YCC_RANGE} {
  update_PARAM_VALUE.MAX_INPUT_WIDTH [set PARAM_VALUE.MAX_INPUT_WIDTH] [set PARAM_VALUE.SUPPORTED_VICS]
  update_PARAM_VALUE.MAX_INPUT_HEIGHT [set PARAM_VALUE.MAX_INPUT_HEIGHT] [set PARAM_VALUE.SUPPORTED_VICS]
  update_PARAM_VALUE.ENABLE_HDMI_AUDIO [set PARAM_VALUE.ENABLE_HDMI_AUDIO] [set PARAM_VALUE.DVI_ONLY]
  update_PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ [set PARAM_VALUE.AUDIO_SAMPLE_RATE_HZ] [set PARAM_VALUE.ENABLE_HDMI_AUDIO] [set PARAM_VALUE.DVI_ONLY]
  update_PARAM_VALUE.COLORIMETRY [set PARAM_VALUE.COLORIMETRY] [set PARAM_VALUE.DVI_ONLY]
  update_PARAM_VALUE.YCC_RANGE [set PARAM_VALUE.YCC_RANGE] [set PARAM_VALUE.DVI_ONLY]
  update_MODELPARAM_VALUE.MAX_INPUT_WIDTH [ipgui::get_modelparamspec MAX_INPUT_WIDTH -of $IPINST] [set PARAM_VALUE.MAX_INPUT_WIDTH]
  update_MODELPARAM_VALUE.MAX_INPUT_HEIGHT [ipgui::get_modelparamspec MAX_INPUT_HEIGHT -of $IPINST] [set PARAM_VALUE.MAX_INPUT_HEIGHT]
  update_MODELPARAM_VALUE.DVI_ONLY [ipgui::get_modelparamspec DVI_ONLY -of $IPINST] [set PARAM_VALUE.DVI_ONLY]
}
proc update_PARAM_VALUE.RX_ENABLE_YCC {PARAM_VALUE.RX_ENABLE_YCC PARAM_VALUE.DIRECTION PARAM_VALUE.DVI_ONLY} {
  _evip_set_enabled [set PARAM_VALUE.RX_ENABLE_YCC] [expr {[_evip_is_on [set PARAM_VALUE.DIRECTION]] && ![_evip_is_on [set PARAM_VALUE.DVI_ONLY]]}]
}

