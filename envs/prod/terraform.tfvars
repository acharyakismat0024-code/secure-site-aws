# prod: keep data safe. The table can't be deleted until
# deletion_protection is switched off and applied.
environment                 = "prod"
log_retention_days          = 90
deletion_protection         = true
point_in_time_recovery      = true
kms_deletion_window_days    = 30
secret_recovery_window_days = 7
