variable "maintenance_window" {
  description = "Weekly window in which clusters are restarted to apply updates."
  type = object({
    day_of_week  = string
    frequency    = string
    start_hour   = number
    start_minute = number
  })
}
