"""
    process_dsp_auto_phy(processing_config, l200::LegendData, period::DataPeriod, run::DataRun;
        reprocess::Bool=false, timeout::Real=0, use_cache::Bool=true)

Run the reduced DSP on the `phy` raw data of the HPGe detectors (`geds`) of a run, for an auto-production without
optimized filter parameters.

It runs instead of [`process_dsp_phy`](@ref) and writes the same `jldsp` files with fewer columns: those of
`LegendDSP.dsp_icpc_auto_compressed`, which the quality cuts, the calibration of `e_10410`, the A/E calibration of `a_mwa`
and the stability plots need. The PMTs, the SiPMs and the `additional_detectors` of the DSP
configuration are not processed, so the event processors cannot use this output. Do not select both in one production:
the detectors that the other processor has written are skipped, or replaced with `reprocess`.

For every raw `phy` file of the run, each detector is processed with its DSP configuration and its pole-zero decay time, in
three [`@process_step`](@ref)s: `DSP parameters of <detector> in <filekey>`, `raw data loading of <detector> in <filekey>` and
`DSP of <detector> in <filekey>`. A detector fails, and the others go on, if its decay time is missing or if its raw data or
its DSP throws an error.

# Inputs
- `raw` tier of the `phy` filekeys of the run listed in the runinfo, except the filekeys marked unprocessable
- `dataprod_config(l200).dsp(filekey)`; the filter parameters are its `flt_defaults`
- the decay time of each detector from `get_dsp_pars(l200, filekey, detector, :pz)`. An auto-production takes fixed values
  from the metadata overrides `par/ppars/pz`.
- the QC evaluator from `load_qc_evaluator(l200, filekey)`

# Outputs
- `jldsp` tier file for each filekey, with one table per detector
- run report `:dsp_auto_phy`, with one row per filekey (number of processed detectors, failed detectors, time, allocations) and
  the time of each detector summed over the filekeys (see [`JuLeAna.timing_table`](@ref))

# Keywords
- `reprocess`: remove the existing `jldsp` files and process all detectors again; otherwise detectors already present in a file are skipped
- `timeout`: seconds allowed per filekey in `parallel` (0 = no limit)
- `use_cache`: write each output file to a local cache directory first and move it to its place when done; otherwise write it next to its final location (default: `true`)

# Returns
Return `nothing`.
"""
function process_dsp_auto_phy(processing_config, l200::LegendData, period::DataPeriod, run::DataRun; reprocess::Bool = false,
                              timeout::Real = 0, use_cache::Bool = true)
    return auto_dsp(processing_config, l200, period, run, :phy, :process_dsp_auto_phy; reprocess, timeout, use_cache)
end

register_processor!(process_dsp_auto_phy; output_tiers = [:jldsp],
                    items = (_, l200, period, run) -> run_filekeys(l200, period, run, :phy))
