# Podium — every published number comes from one of these commands (spec §9).
DATASET ?= mainnet-ethusdc500-26198000-26414000
RUN ?= full
PY ?= python3

.PHONY: fetch crosscheck validate derive test test-pipeline replay report reference evidence study study-fetch check-local demo-local sizes \
        verify-live explain mutation keeper-start keeper-stop keeper-log markets markets-fetch try

fetch:            ## network: pull logs and headers, validate, pin
	$(PY) -m pipeline.fetch --dataset $(DATASET)

crosscheck:       ## network: re-pull swaps from a second operator and compare
	$(PY) -m pipeline.crosscheck --dataset $(DATASET)

validate:         ## offline checks on the committed tape
	$(PY) -m pipeline.validate --dataset $(DATASET)

derive:           ## LP statistics, periods, packed tape, fee-growth fixture
	$(PY) -m pipeline.derive --dataset $(DATASET)

test-pipeline:
	$(PY) -m unittest discover -s pipeline/tests -t .

test: test-pipeline
	forge test

sizes:
	forge build --sizes --skip test --skip script

# Run ids and row ranges (spec §10.6): dev 0-29703, holdout 29704-47255, full 0-47255.
replay:
	@case "$(RUN)" in \
	  dev) FROM=0; TO=29703;; holdout) FROM=29704; TO=47255;; *) FROM=0; TO=47255;; esac; \
	  FOUNDRY_PROFILE=replay DATASET=$(DATASET) RUN_ID=$(RUN) ROW_FROM=$${FROM} ROW_TO=$${TO} \
	  forge test --match-contract ReplayFull -vv

reference:
	$(PY) -m sim.reference --dataset $(DATASET) --run $(RUN)

report:
	$(PY) -m pipeline.report --dataset $(DATASET) --run $(RUN)

evidence: derive test
	$(MAKE) replay RUN=dev && $(MAKE) replay RUN=holdout && $(MAKE) replay RUN=full
	$(MAKE) reference RUN=full && $(MAKE) report RUN=full

study-fetch:      ## network: pull every 30-day window since 2025 and compare it with a second operator (about an hour)
	$(PY) -m pipeline.study fetch && $(PY) -m pipeline.study crosscheck

study:            ## replay every window, the long run and the tables (docs/study.md)
	$(PY) -m pipeline.study run && $(PY) -m pipeline.study long && $(PY) -m pipeline.study follow && $(PY) -m pipeline.study table && \
	$(PY) -m pipeline.study bundles

markets-fetch:    ## network: the same windows of two more pools, and a second operator (about two hours)
	$(PY) -m pipeline.markets fetch && $(PY) -m pipeline.markets crosscheck

markets:          ## replay them and write the tables (docs/markets.md)
	$(PY) -m pipeline.markets run; $(PY) -m pipeline.markets table

try:              ## examples/MyCurator.sol as a fourth curator on a real month (docs/curate.md)
	$(PY) scripts/podium.py try

verify-live:      ## live contracts = this repository's build, and the last 200 live settlements recomputed (ARGS=--all for every one)
	forge build --skip test --skip script && $(PY) scripts/podium.py verify $(ARGS)

explain:          ## one settlement in words: make explain, make explain E=171, make explain E=125 RUN_ID=full
	$(PY) scripts/podium.py explain $(E) $(if $(RUN_ID),--run $(RUN_ID))

mutation:         ## plants one small bug at a time in a copy of the repository and checks that a test notices (test/mutation/results.md)
	$(PY) test/mutation/run.py

# The live vault moves only while a keeper runs. This one runs in the background as a user service (Linux with systemd),
# about 5 times cheaper than the default speed (0.00008 test ETH an hour, measured 2026-12-03). It reads the deployer key from .env, and a reboot stops it.
keeper-start:
	systemd-run --user --unit=podium-keeper --description="Podium live keeper" -p WorkingDirectory=$(CURDIR) \
	  -p EnvironmentFile=$(CURDIR)/.env -p Restart=on-failure -p RestartSec=30 -E PATH=$(HOME)/.foundry/bin:/usr/bin:/bin \
	  /usr/bin/env python3 -u scripts/keeper-live.py --loop --speed 12 --tick 20

keeper-stop:
	systemctl --user stop podium-keeper

keeper-log:
	journalctl --user -u podium-keeper -n 20 --no-pager

check-local:
	$(PY) scripts/check-local.py

demo-local:
	$(PY) scripts/demo-local.py
