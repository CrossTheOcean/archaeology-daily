.PHONY: test configure clean

test:
	bash scripts/test.sh

configure:
	python3 scripts/configure.py

clean:
	rm -rf .test-runtime local
