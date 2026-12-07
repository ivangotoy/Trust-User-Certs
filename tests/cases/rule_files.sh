# A rule on the last line of a rules file counts also without a final
# newline, as many editors save it: in the trust store and in the status.

test_last_rule_without_a_newline_applies() {
  new_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  user_cert other-ca.pem "$OTHER_HASH.0"
  printf '# comment\n%s' "$OTHER_HASH" >"$TUC_DATA/exclude_hashes"
  printf '# comment\nTUC Test Root' >"$TUC_DATA/exclude_subjects"
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_no_file "$TUC_APEX/$OTHER_HASH.0" "hash rule on the last line"
  assert_no_file "$TUC_APEX/$TEST_HASH.0" "subject rule on the last line"
  assert_eq "$(count "$TUC_APEX")" 3 "store size"
  st=$(run_mod service.sh --status)
  assert_eq "$(printf '%s\n' "$st" | sed -n 's/^USER_EXCLUDED=//p')" 2 "USER_EXCLUDED"
  assert_eq "$(printf '%s\n' "$st" | sed -n 's/^USER_TRUSTED=//p')" 0 "USER_TRUSTED"
  assert_eq "$(run_mod service.sh --certs | cut -d'|' -f1,3 | sort | tr '\n' ' ')" \
    "$TEST_HASH.0|x $OTHER_HASH.0|x " "cert list"
}
