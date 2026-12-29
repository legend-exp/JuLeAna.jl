# Reduced DSP of the HPGe detectors for the `category` data of a run without optimized filter
# parameters, shared by `process_dsp_auto_cal` and `process_dsp_auto_phy`: one `jldsp` file per
# filekey, as `process_dsp_cal` writes it, with the columns of `dsp_icpc_auto_compressed`.
function auto_dsp(processing_config, l200::LegendData, period::DataPeriod, run::DataRun, category::Symbol, process_name::Symbol;
                  reprocess::Bool, timeout::Real, use_cache::Bool)
    @info "Process reduced $category DSP for period $period and run $run"

    filekeys = run_filekeys(l200, period, run, category)

    filekey = start_filekey(l200, (period, run, category))
    @info "Found start filekey $filekey"

    chinfo = channelinfo(l200, filekey; system = :geds) |> detector_filter(processing_config, process_name)
    @info "Loaded channel info with $(length(chinfo)) detectors"

    dsp_config_pd = dataprod_config(l200).dsp(filekey)
    @debug "Loaded DSP config: $(lstring(dsp_config_pd))"

    f_evaluate_qc = load_qc_evaluator(l200, filekey)

    if reprocess
        @info "Reprocess all filekeys and detectors"
    else
        @info "Only reprocess filekeys and detectors that are not processed yet"
    end

    # create log line Tuple
    log_nt = NamedTuple{(:Filekey, :Status, Symbol("Number of Processed Detectors"), Symbol("Failed Detectors"), Symbol("Total Time"),
                         Symbol("Total Allocated"), :Error)}

    # flush stdout
    flush(stdout)

    function filekey_dsp(fk::FileKey)
        dsp_timer = TimerOutput()
        rawfilename, dspfilename = l200.tier[:raw, fk], l200.tier[:jldsp, fk]
        @info "Processing file: $(basename(rawfilename))"
        @info "Using output file: $(basename(dspfilename))"
        n_detectors = 0
        failed_detectors = DetectorId[]
        write_files(dspfilename; use_cache, mode = CreateOrModify()) do outfilename
            if reprocess && isfile(dspfilename)
                @info "Reprocess $(basename(dspfilename)), remove old DSP."
                rm(outfilename, force = true)
            end

            lh5open(outfilename, "cw") do outdata
                processed_detectors = stored_detectors(outdata, "jldsp")

                @debug_progress "Filekey: $fk" for chinfo_det in chinfo
                    ch = chinfo_det.channel
                    det = chinfo_det.detector

                    # check if detector can be processed
                    detector_selected(det) || continue
                    if "$det" in processed_detectors && !reprocess && !redo_detector(det)
                        @info "Detector $det ($ch) already processed, skip"
                        n_detectors += 1
                        continue
                    end

                    @debug "Processing detector $det ($ch)"
                    @timeit dsp_timer "$det" begin
                        # process data; a failed step fails the detector only
                        outdata_det = try
                            dsp_config_det, pars_tau_det = @process_step "DSP parameters of $det in $fk" begin
                                tau = get_dsp_pars(l200, filekey, det, :pz)
                                isempty(tau) && throw(ArgumentError("no decay time for $det"))
                                (DSPConfig(merge(dsp_config_pd.default, get(dsp_config_pd, det, PropDict()))), tau)
                            end
                            @debug "Loaded DSP config: $(lstring(dsp_config_det))"
                            raw_data_det = @process_step "raw data loading of $det in $fk" read_ldata(l200, DataTier(:raw), fk, det)
                            @process_step "DSP of $det in $fk" begin
                                dsp_icpc_auto_compressed(raw_data_det, dsp_config_det, pars_tau_det.τ; f_evaluate_qc)
                            end
                        catch e
                            e isa ProcessStepError || rethrow()
                            push!(failed_detectors, det)
                            continue
                        end
                        # save data to hdf5
                        "$det" in processed_detectors && delete_entry!(outdata, "jldsp/$det")
                        outdata[:jldsp, det] = outdata_det
                        n_detectors += 1
                        # flush streams
                        flush(stdout)
                        flush(stderr)
                    end
                end
            end
            @info "Finished processing file: $(basename(rawfilename))"
        end
        if n_detectors == 0
            @warn "No detectors processed in $(basename(rawfilename))"
        end

        # create total timer by summing over memory usage and time
        total_time = canonicalize(Dates.Nanosecond(TimerOutputs.tottime(dsp_timer)))
        total_allocated = Base.format_bytes(TimerOutputs.totallocated(dsp_timer))

        # create log
        log_fk = log_nt((fk, ProcessStatus(ifelse(isempty(failed_detectors), 1, 0)), "$(n_detectors)/$(length(chinfo))",
                         string.(failed_detectors), total_time, total_allocated, ""))

        return (timer = dsp_timer, log = log_fk, processed = true)
    end

    # get start time
    start_time = now()

    # execute in parallel
    result_dsp = parallel(filekey_dsp, filekeys, log_nt; timeout = timeout, retry = false, process_name = "$period-$run-$process_name")

    @info "Finished reduced DSP for period $period and run $run"

    report = lreport()
    lreport!(report, "# Main Log")
    lreport!(report, StructArray(var"Processor Status" = [master_status(processing_config, process_name, result_dsp)]))
    lreport!(report, "Date of processing: $(utc_timestamp())")
    lreport!(report, "Total Processing time: $(canonicalize(now() - start_time))")
    lreport!(report, dsp_cal_log_text)
    lreport!(report, "# Metadata")
    lreport!(report, create_metadatatbl(filekey))
    lreport!(report, "# Results")
    lreport!(report, filekey_logtbl(l200, result_dsp))
    lreport!(report, "# Total Timing")
    lreport!(report, timing_table(result_dsp))

    @info "Write log report"
    write_report(get_rreportfilename(l200, filekey, Symbol(report_name(process_name))), report)
    @info report

    # flush stdout
    return flush(stdout)
end
